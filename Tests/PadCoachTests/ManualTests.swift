import AppKit
import CryptoKit
import PDFKit
import SwiftUI
import XCTest
@testable import PadCoach
@testable import APC64Kit
@testable import OverlayCore

/// Builds a small multi-page PDF with known text positions, standing in for the user guide
/// (the real guide is never downloaded in tests).
enum ManualFixture {
    static let pages: [[(text: String, origin: CGPoint)]] = [
        [("APC64 User Guide", CGPoint(x: 72, y: 72)), ("Introduction", CGPoint(x: 72, y: 120))],
        [("5.3 Step Sequencer", CGPoint(x: 72, y: 72)), ("To enter Step Sequencer mode, press the STEP SEQ button.", CGPoint(x: 72, y: 120))],
        [("Send to USB: Enables or disables the pad from sending note data over USB.", CGPoint(x: 72, y: 72))],
    ]

    static func data(pages: [[(text: String, origin: CGPoint)]] = ManualFixture.pages) -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        let consumer = CGDataConsumer(data: data as CFMutableData)!
        let context = CGContext(consumer: consumer, mediaBox: &box, nil)!
        for page in pages {
            context.beginPDFPage(nil)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            for line in page {
                // Origins are top-left based; PDF drawing is bottom-left based.
                (line.text as NSString).draw(
                    at: CGPoint(x: line.origin.x, y: box.height - line.origin.y - 14),
                    withAttributes: [.font: NSFont.systemFont(ofSize: 14)]
                )
            }
            NSGraphicsContext.restoreGraphicsState()
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

@MainActor
final class ManualTests: XCTestCase {
    private var tempDirectories: [URL] = []

    override func tearDown() {
        for url in tempDirectories {
            try? FileManager.default.removeItem(at: url)
        }
        tempDirectories.removeAll()
        super.tearDown()
    }

    private func tempDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("apc64-manual-\(UUID().uuidString)", isDirectory: true)
        tempDirectories.append(url)
        return url
    }

    private func installedLibrary() throws -> ManualLibrary {
        let data = ManualFixture.data()
        let library = ManualLibrary(directory: tempDirectory(), source: APC64Device.userGuide, expectedSHA256: ManualFixture.sha256(data))
        try library.install(data)
        return library
    }

    private func makeModel(library: ManualLibrary? = nil, state: UIStateStore? = nil) throws -> OverlayModel {
        OverlayModel(startServices: false, autoClaimDAW: false, manual: try library ?? installedLibrary(), uiState: state ?? .memory())
    }

    func testManualCommandParsing() {
        XCTAssertEqual(try? Command.parse("manual status").get(), .manual(.status))
        XCTAssertEqual(try? Command.parse("manual fetch").get(), .manual(.fetch(from: nil)))
        XCTAssertEqual(try? Command.parse("manual fetch --from /tmp/guide.pdf").get(), .manual(.fetch(from: "/tmp/guide.pdf")))
        XCTAssertEqual(try? Command.parse("manual search send to usb --limit 3").get(), .manual(.search(query: "send to usb", limit: 3)))
        XCTAssertEqual(try? Command.parse("manual text 30").get(), .manual(.text(page: 30)))
        XCTAssertEqual(try? Command.parse("manual hide").get(), .manual(.hide))
        XCTAssertEqual(
            try? Command.parse(#"manual image 30 --find "STEP SEQ" --box 10,20,30,40 --scale 1.5 --out /tmp/p.png"#).get(),
            .manual(.image(page: 30, highlights: ManualHighlightSpec(find: ["STEP SEQ"], boxes: [CGRect(x: 10, y: 20, width: 30, height: 40)]), scale: 1.5, out: "/tmp/p.png"))
        )
        XCTAssertEqual(
            try? Command.parse(#"manual show 31 --find Last --text "Pattern length""#).get(),
            .manual(.show(page: 31, highlights: ManualHighlightSpec(find: ["Last"]), caption: "Pattern length"))
        )

        let failures: [(String, String)] = [
            ("manual", "usage: manual"),
            ("manual bogus", "unknown manual subcommand"),
            ("manual status now", "usage: manual status"),
            ("manual hide now", "usage: manual hide"),
            ("manual fetch --from", "usage: manual fetch"),
            ("manual search", "usage: manual search"),
            ("manual search x --limit 0", "--limit expects"),
            ("manual search x --verbose", "unknown option: --verbose"),
            ("manual text", "usage: manual text"),
            ("manual text two", "usage: manual text"),
            ("manual show", "usage: manual show"),
            ("manual show 3 --find", "--find requires text"),
            ("manual show 3 --box 1,2,3", "--box expects"),
            ("manual show 3 --box 1,2,0,4", "--box expects"),
            ("manual show 3 --scale 2", "unknown option for manual show"),
            ("manual image 3 --text hi", "unknown option for manual image"),
            ("manual image 3 --scale 9", "--scale expects"),
            ("manual image 3 --out", "--out requires"),
            ("manual show 3 --text", "--text requires"),
        ]
        for (line, message) in failures {
            guard case .failure(let err) = Command.parse(line) else {
                XCTFail("expected failure for \(line)")
                continue
            }
            XCTAssertTrue(err.localizedDescription.contains(message), "\(line): \(err.localizedDescription)")
        }
    }

    func testFetchVerifiesChecksumAndReportsStatus() async throws {
        let data = ManualFixture.data()
        let directory = tempDirectory()
        let library = ManualLibrary(directory: directory, source: APC64Device.userGuide, expectedSHA256: ManualFixture.sha256(data))
        let model = try makeModel(library: library)

        XCTAssertEqual((try json(model.handle("manual status")))["installed"] as? Bool, false)
        XCTAssertTrue(model.handle("manual text 1").text().contains("manual not installed; run `manual fetch`"))

        library.download = { _ in Data("not the guide".utf8) }
        let mismatch = await model.handleAsync("manual fetch")
        XCTAssertTrue(mismatch.text().contains("checksum mismatch"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: library.fileURL.path), "a rejected download is not saved")

        var requested: URL?
        library.download = { url in
            requested = url
            return data
        }
        let fetched = try json(await model.handleAsync("manual fetch"))
        XCTAssertEqual(requested, APC64Device.userGuide.url)
        XCTAssertEqual(fetched["installed"] as? Bool, true)
        XCTAssertEqual(fetched["pages"] as? Int, 3)

        // Importing a local copy goes through the same verification.
        let copy = directory.appendingPathComponent("copy.pdf")
        try data.write(to: copy)
        let imported = await model.handleAsync("manual fetch --from \(copy.path)")
        XCTAssertEqual(try json(imported)["installed"] as? Bool, true)
        let unreadable = await model.handleAsync("manual fetch --from /nonexistent/guide.pdf")
        XCTAssertTrue(unreadable.text().contains("cannot read"))
        XCTAssertTrue(model.handle("manual fetch").text().contains("runs asynchronously"), "the sync path never downloads")

        let notPDF = Data("%PDF-nope".utf8)
        let strict = ManualLibrary(directory: tempDirectory(), source: APC64Device.userGuide, expectedSHA256: ManualFixture.sha256(notPDF))
        XCTAssertThrowsError(try strict.install(notPDF)) { XCTAssertTrue($0.localizedDescription.contains("not a readable PDF")) }
    }

    func testSearchTextAndFindForAgents() throws {
        let model = try makeModel()

        XCTAssertEqual(model.handle("manual search step sequencer").text(), "p.2 (2×): 5.3 Step Sequencer")
        XCTAssertEqual(model.handle("manual search usb --limit 1").text(), "p.3 (2×): Send to USB: Enables or disables the pad from sending note data over USB.")
        XCTAssertEqual(model.handle("manual search theremin").text(), "no matches for \"theremin\"")

        let page2 = model.handle("manual text 2").text()
        XCTAssertTrue(page2.contains("press the STEP SEQ button"))
        XCTAssertTrue(model.handle("manual text 9").text().contains("page out of range (1..3)"))
        XCTAssertTrue(model.handle("manual text 0").text().contains("page out of range"))

        // Exact case and whole words win over fragments: "STEP SEQ" is the button, not "Step Sequencer".
        let exact = try model.manual.find("STEP SEQ", onPage: 2)
        XCTAssertEqual(exact.count, 1)
        let rect = try XCTUnwrap(exact.first)
        XCTAssertEqual(rect.minY, 120, accuracy: 6, "boxes use a top-left origin")
        XCTAssertEqual(try model.manual.find("step sequencer", onPage: 2).count, 2, "falls back to case-insensitive")
        XCTAssertEqual(try model.manual.find("Seq", onPage: 2).count, 2, "falls back to fragments when no whole word matches")
        XCTAssertEqual(ManualLibrary.snippet(for: "zzz", in: "\n  first line\nsecond"), "first line")
        XCTAssertEqual(ManualLibrary.snippet(for: "x", in: String(repeating: "x", count: 200)).count, 160)
    }

    func testBlankPagesAndMatchesAtPageEdges() throws {
        let data = ManualFixture.data(pages: [[("SHIFT", CGPoint(x: 72, y: 72))], []])
        let library = ManualLibrary(directory: tempDirectory(), source: APC64Device.userGuide, expectedSHA256: ManualFixture.sha256(data))
        try library.install(data)
        XCTAssertEqual(try library.text(page: 2), "", "a page without a text layer reads as empty")
        XCTAssertEqual(try library.find("SHIFT", onPage: 1).count, 1, "a whole word at the very start and end of a page")
        XCTAssertEqual(try library.search("shift", limit: 5), [ManualLibrary.SearchHit(page: 1, matches: 1, snippet: "SHIFT")])
        XCTAssertEqual(try library.find("SHIFT", onPage: 2), [])
    }

    func testImageRendersPageWithHighlightsToPNG() throws {
        let model = try makeModel()
        let out = tempDirectory().appendingPathComponent("p2.png")
        let result = try json(model.handle(#"manual image 2 --find "STEP SEQ" --box 10,10,20,20 --scale 1 --out \#(out.path)"#))
        XCTAssertEqual(result["path"] as? String, out.path)
        XCTAssertEqual(result["width"] as? Int, 595)
        XCTAssertEqual(result["height"] as? Int, 842)
        XCTAssertEqual((result["highlights"] as? [Any])?.count, 2)
        let image = try XCTUnwrap(NSImage(contentsOf: out)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let rep = NSBitmapImageRep(cgImage: image)
        let tint = try XCTUnwrap(rep.colorAt(x: 20, y: 20)?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(tint.redComponent, 0.9)
        XCTAssertLessThan(tint.blueComponent, 0.8, "highlight boxes are tinted amber at their top-left position")

        let defaultPath = try json(model.handle("manual image 1"))["path"] as? String
        XCTAssertEqual(defaultPath, model.manual.rendersDirectory.appendingPathComponent("page-1.png").path)
        XCTAssertTrue(model.handle("manual image 2 --find Theremin").text().contains("\"Theremin\" not found on page 2; try `manual search`"))
        XCTAssertTrue(model.handle("manual image 2 --box 900,900,10,10").text().contains("outside page 2"))
    }

    func testShowFlipHideAndPersistViewerState() throws {
        let stateURL = tempDirectory().appendingPathComponent("state/ui-state.json")
        let store = UIStateStore(url: stateURL)
        let model = try makeModel(state: store)

        let shown = try json(model.handle(#"manual show 2 --find "STEP SEQ" --text "Press STEP SEQ""#))
        XCTAssertEqual(shown["page"] as? Int, 2)
        XCTAssertEqual(shown["caption"] as? String, "Press STEP SEQ")
        XCTAssertEqual(model.manualView?.highlights.count, 1)
        XCTAssertEqual((model.stateJSON()["manualPage"] as? [String: Any])?["page"] as? Int, 2)
        XCTAssertEqual((try json(model.handle("manual status"))["showing"] as? [String: Any])?["page"] as? Int, 2)
        XCTAssertEqual(store.state, UIState(manualOpen: true, manualPage: 2, manualPages: ["apc64": 2]))

        let seq = model.stateJSON()["latestSeq"] as? Int ?? 0
        model.turnManualPage(by: 1)
        XCTAssertEqual(model.manualView?.page, 3)
        XCTAssertEqual(model.manualView?.highlights, [], "highlights belong to the page the agent showed")
        XCTAssertNil(model.manualView?.caption)
        XCTAssertEqual(model.events.first?.kind, "manual-page")
        XCTAssertEqual(model.events.first?.value, 3)
        model.turnManualPage(by: 1)
        XCTAssertEqual(model.manualView?.page, 3, "clamped at the last page")
        XCTAssertEqual(model.stateJSON()["latestSeq"] as? Int, seq + 1, "no event when the page does not change")
        model.turnManualPage(by: -1)
        XCTAssertEqual(model.manualView?.highlights.count, 1, "flipping back restores the agent's highlights")
        XCTAssertEqual(model.manualView?.caption, "Press STEP SEQ")
        XCTAssertEqual(store.state.manualPage, 2)

        // The saved state survives a restart.
        let reloaded = UIStateStore(url: stateURL)
        XCTAssertEqual(reloaded.state, UIState(manualOpen: true, manualPage: 2, manualPages: ["apc64": 2]))

        model.hideManual(byUser: true)
        XCTAssertNil(model.manualView)
        XCTAssertEqual(model.events.first?.kind, "manual-closed")
        XCTAssertEqual(store.state, UIState(manualOpen: false, manualPage: 2, manualPages: ["apc64": 2]), "the last page is remembered after closing")
        model.turnManualPage(by: 1) // closed viewer ignores page keys
        XCTAssertNil(model.manualView)

        _ = model.handle("manual show 1")
        let beforeHide = model.stateJSON()["latestSeq"] as? Int
        XCTAssertEqual(model.handle("manual hide").text(), "ok")
        XCTAssertEqual(model.stateJSON()["latestSeq"] as? Int, beforeHide, "agent closes are not reported back as user actions")
        _ = model.handle("manual show 1")
        _ = model.handle("clear")
        XCTAssertNil(model.manualView, "clear closes the viewer")
        XCTAssertFalse(store.state.manualOpen)
        XCTAssertTrue(model.handle("manual show 1 --find Theremin").text().hasPrefix("error:"))
        XCTAssertNil(model.manualView, "a failed show leaves the viewer closed")
    }

    func testUserToggleOpensAtLastPageAndRestoreReopensAfterLaunch() async throws {
        let data = ManualFixture.data()
        let library = ManualLibrary(directory: tempDirectory(), source: APC64Device.userGuide, expectedSHA256: ManualFixture.sha256(data))
        var downloads = 0
        library.download = { _ in
            downloads += 1
            return data
        }
        let store = UIStateStore.memory()
        store.update { $0.manualPage = 3 }
        let model = try makeModel(library: library, state: store)

        await model.toggleManualByUser()
        XCTAssertEqual(downloads, 1, "the HUD button downloads the guide on first use")
        XCTAssertEqual(model.manualView?.page, 3, "opens at the last viewed page")
        XCTAssertEqual(model.events.first?.kind, "manual-opened")
        await model.toggleManualByUser()
        XCTAssertNil(model.manualView)
        XCTAssertEqual(model.events.first?.kind, "manual-closed")

        library.download = { _ in throw CmdError("offline") }
        let offline = try makeModel(library: ManualLibrary(directory: tempDirectory(), source: APC64Device.userGuide), state: .memory())
        (offline.manual).download = { _ in throw CmdError("offline") }
        await offline.toggleManualByUser()
        XCTAssertNil(offline.manualView)
        XCTAssertEqual(offline.events.first?.kind, "manual-error")
        XCTAssertTrue(offline.events.first?.message.contains("offline") == true)

        // Restore at launch: only when it was open and the page still exists.
        let reopen = UIStateStore.memory()
        reopen.update {
            $0.manualOpen = true
            $0.manualPage = 2
        }
        let restored = try makeModel(state: reopen)
        restored.restoreSavedManual()
        XCTAssertEqual(restored.manualView?.page, 2)

        let stale = UIStateStore.memory()
        stale.update {
            $0.manualOpen = true
            $0.manualPage = 40
        }
        let staleModel = try makeModel(state: stale)
        staleModel.restoreSavedManual()
        XCTAssertNil(staleModel.manualView)
        XCTAssertFalse(stale.state.manualOpen, "an unusable saved page is forgotten")
    }

    func testStateStoreUsesXDGStateHomeAndSurvivesBadFiles() throws {
        let home = URL(fileURLWithPath: "/Users/someone")
        XCTAssertEqual(UIStateStore.defaultURL(environment: [:], home: home).path, "/Users/someone/.local/state/padcoach/ui-state.json")
        XCTAssertEqual(UIStateStore.defaultURL(environment: ["XDG_STATE_HOME": "/srv/state"], home: home).path, "/srv/state/padcoach/ui-state.json")
        XCTAssertEqual(UIStateStore.defaultURL(environment: ["XDG_STATE_HOME": "relative"], home: home).path, "/Users/someone/.local/state/padcoach/ui-state.json", "relative values are ignored per the spec")

        let url = tempDirectory().appendingPathComponent("ui-state.json")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{not json".utf8).write(to: url)
        let store = UIStateStore(url: url)
        XCTAssertEqual(store.state, UIState(), "a corrupt file falls back to defaults")
        store.update { $0.hudFrame = StoredRect(CGRect(x: 10, y: 20, width: 300, height: 200)) }
        let saved = try JSONDecoder().decode(UIState.self, from: Data(contentsOf: url))
        XCTAssertEqual(saved.hudFrame?.rect, CGRect(x: 10, y: 20, width: 300, height: 200))

        // Unwritable location: the update is kept in memory and reported, not fatal.
        let blocked = UIStateStore(url: URL(fileURLWithPath: "/dev/null/ui-state.json"))
        blocked.update { $0.manualPage = 4 }
        XCTAssertEqual(blocked.state.manualPage, 4)
    }

    func testSavedFramesAreOnlyReusedWhileVisible() {
        let screens = [CGRect(x: 0, y: 0, width: 2560, height: 1415)]
        XCTAssertEqual(StoredRect(CGRect(x: 100, y: 100, width: 700, height: 900)).usable(on: screens), CGRect(x: 100, y: 100, width: 700, height: 900))
        XCTAssertNil(StoredRect(CGRect(x: -3000, y: 100, width: 700, height: 900)).usable(on: screens), "frame on an unplugged display")
        XCTAssertNil(StoredRect(CGRect(x: 2530, y: 100, width: 700, height: 900)).usable(on: screens), "only a sliver visible")
        XCTAssertNil(StoredRect(CGRect(x: 0, y: 0, width: 0, height: 10)).usable(on: screens))
    }

    func testViewerGeometryKeysAndPanelLifecycle() throws {
        _ = NSApplication.shared
        XCTAssertEqual(ManualPanel.pageDelta(keyCode: 123, characters: nil), -1)
        XCTAssertEqual(ManualPanel.pageDelta(keyCode: 124, characters: nil), 1)
        XCTAssertEqual(ManualPanel.pageDelta(keyCode: 4, characters: "h"), -1)
        XCTAssertEqual(ManualPanel.pageDelta(keyCode: 37, characters: "L"), 1)
        XCTAssertNil(ManualPanel.pageDelta(keyCode: 0, characters: "a"))

        let visible = CGRect(x: 0, y: 0, width: 2560, height: 1415)
        let page = CGSize(width: 595, height: 842)
        let size = ManualPanelController.panelSize(page: page, visible: visible)
        XCTAssertEqual(size.height, (1415 * 0.78).rounded(), accuracy: 2)
        XCTAssertEqual(size.width / (size.height - ManualPanelController.headerHeight), 595 / 842, accuracy: 0.01)

        // Resizes keep the page's aspect ratio: the dragged edge drives the other one.
        let current = ManualPanelController.fitted(width: 600, page: page)
        let wider = ManualPanelController.constrainedResize(from: current, to: CGSize(width: 700, height: current.height + 5), page: page)
        XCTAssertEqual(wider, CGSize(width: 700, height: (CGFloat(30) + CGFloat(700) * 842 / 595).rounded()))
        let taller = ManualPanelController.constrainedResize(from: current, to: CGSize(width: 602, height: current.height + 200), page: page)
        XCTAssertEqual(taller.width, ((current.height + 200 - 30) * 595 / 842).rounded(), accuracy: 1)
        XCTAssertEqual((taller.height - 30) / taller.width, 842 / 595, accuracy: 0.01)
        XCTAssertEqual(ManualPanelController.fitted(width: 100, page: page).width, ManualPanelController.minimumWidth, "never narrower than the minimum")

        let hud = CGRect(x: 1588, y: 859, width: 952, height: 506)
        let beside = ManualPanelController.defaultFrame(size: CGSize(width: 749, height: 1100), anchor: hud, screens: [visible])
        XCTAssertEqual(beside.maxX, hud.minX - 16, "opens left of the HUD")
        XCTAssertEqual(beside.maxY, hud.maxY, "top-aligned with the HUD")
        let cramped = ManualPanelController.defaultFrame(size: CGSize(width: 749, height: 1100), anchor: CGRect(x: 100, y: 859, width: 952, height: 506), screens: [visible])
        XCTAssertEqual(cramped.minX, 20, "falls back to the screen edge without room beside the HUD")
        let noHUD = ManualPanelController.defaultFrame(size: CGSize(width: 749, height: 2000), anchor: nil, screens: [visible])
        XCTAssertEqual(noHUD.height, visible.height, "never taller than the screen")

        let store = UIStateStore.memory()
        let model = try makeModel(state: store)
        let controller = ManualPanelController(model: model, anchor: { hud })
        XCTAssertFalse(controller.isShowing)
        _ = model.handle("manual show 2")
        XCTAssertTrue(controller.isShowing)
        let panel = try XCTUnwrap(controller.panel)
        XCTAssertTrue(panel.canBecomeKey, "clicking the viewer gives it the page keys")
        XCTAssertFalse(panel.canBecomeMain)
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel), "focus never leaves the DAW's app")
        XCTAssertTrue(panel.styleMask.contains(.resizable))
        let proposed = controller.windowWillResize(panel, to: NSSize(width: panel.frame.width + 100, height: panel.frame.height))
        XCTAssertEqual((proposed.height - ManualPanelController.headerHeight) / proposed.width, 842 / 595, accuracy: 0.01, "live resizes are aspect-locked")
        XCTAssertEqual((panel.frame.height - ManualPanelController.headerHeight) / panel.frame.width, 842 / 595, accuracy: 0.01, "opens aspect-locked")

        // A drag of the right edge: the mouse only moves right, so AppKit keeps proposing the
        // starting height. The width must grow steadily instead of flipping between edges.
        controller.windowWillStartLiveResize(Notification(name: NSWindow.willStartLiveResizeNotification, object: panel))
        let dragStart = panel.frame
        var widths: [CGFloat] = []
        for step in 1...6 {
            let size = controller.windowWillResize(panel, to: NSSize(width: dragStart.width + CGFloat(step) * 20, height: dragStart.height))
            panel.setFrame(NSRect(origin: panel.frame.origin, size: size), display: false)
            widths.append(size.width)
        }
        controller.windowDidEndLiveResize(Notification(name: NSWindow.didEndLiveResizeNotification, object: panel))
        XCTAssertEqual(widths, (1...6).map { (dragStart.width + CGFloat($0) * 20).rounded() }, "no oscillation while dragging")

        panel.onTurn(1)
        XCTAssertEqual(model.manualView?.page, 3)
        let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: "h", charactersIgnoringModifiers: "h", isARepeat: false, keyCode: 4))
        panel.keyDown(with: key)
        XCTAssertEqual(model.manualView?.page, 2)

        // Frames stay inside the main screen so AppKit never moves them (CI displays are small).
        let screen = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1024, height: 740)
        let saved = CGRect(x: screen.minX + 40, y: screen.minY + 40, width: 340, height: 520)
        panel.setFrame(saved, display: false)
        NotificationCenter.default.post(name: NSWindow.didEndLiveResizeNotification, object: panel)
        XCTAssertEqual(store.state.manualFrame?.rect, saved, "resizes and moves are saved")

        // The header's close button closes the viewer as a user action; first clicks count.
        let hosting = try XCTUnwrap(panel.contentView as? ManualHostingView)
        XCTAssertTrue(hosting.acceptsFirstMouse(for: nil))
        let shownView = try XCTUnwrap(model.manualView)
        XCTAssertEqual(shownView, shownView)
        XCTAssertNotEqual(shownView, ManualView(page: 2, caption: "other", highlights: [], pageSize: shownView.pageSize, image: shownView.image))
        hosting.rootView.onClose()
        XCTAssertFalse(controller.isShowing)
        XCTAssertEqual(model.events.first?.kind, "manual-closed")
        ManualPanel().onTurn(1) // default handlers are no-ops
        ManualPageView(view: shownView, pageCount: 3).onClose()

        _ = model.handle("manual show 2")
        controller.close()
        XCTAssertFalse(controller.isShowing)
        XCTAssertEqual(model.events.first?.kind, "manual-closed")

        // A saved frame is reused by a fresh viewer, re-fitted to the page with its top edge kept.
        let reopened = ManualPanelController(model: model, anchor: { hud })
        _ = model.handle("manual show 1")
        let fittedHeight: CGFloat = (CGFloat(30) + saved.width * 842 / 595).rounded()
        XCTAssertEqual(reopened.panel?.frame, CGRect(x: saved.minX, y: saved.maxY - fittedHeight, width: saved.width, height: fittedHeight))
        _ = model.handle("manual hide")
    }

    func testRenderManualViewerSnapshotWhenRequested() throws {
        guard let dir = ProcessInfo.processInfo.environment["PADCOACH_SNAPSHOT_DIR"], !dir.isEmpty else { return }
        _ = NSApplication.shared
        let model = try makeModel()
        _ = model.handle(#"manual show 2 --find "STEP SEQ" --text "Press STEP SEQ to enter Step Sequencer mode""#)
        let view = try XCTUnwrap(model.manualView)
        let size = ManualPanelController.fitted(width: 520, page: view.pageSize)
        let hosting = NSHostingView(rootView: ManualPageView(view: view, pageCount: 3).frame(width: size.width, height: size.height))
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        let outputURL = URL(fileURLWithPath: dir, isDirectory: true)
        try FileManager.default.createDirectory(at: outputURL, withIntermediateDirectories: true)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: outputURL.appendingPathComponent("08-manual-viewer.png"))
    }

    private func json(_ response: Response) throws -> [String: Any] {
        guard case .json(let value) = response, let obj = value as? [String: Any] else {
            XCTFail("expected JSON object, got \(response.text())")
            return [:]
        }
        return obj
    }
}
