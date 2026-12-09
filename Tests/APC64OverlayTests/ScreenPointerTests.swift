import AppKit
import SwiftUI
import XCTest
@testable import APC64Overlay
@testable import APC64Kit
@testable import OverlayCore

/// Two Retina displays: the primary at the origin and a secondary to its left, as on a
/// typical desk where global x coordinates of the secondary display are negative.
@MainActor
final class FakeScreenEnvironment: ScreenEnvironment {
    var screenList = [
        ScreenInfo(frame: CGRect(x: 0, y: 0, width: 2560, height: 1440), scale: 2),
        ScreenInfo(frame: CGRect(x: -1728, y: 200, width: 1728, height: 1117), scale: 2),
    ]
    var windowList = [
        WindowInfo(id: 11, owner: "Google Chrome", pid: 100, title: "openDAW", bounds: CGRect(x: 100, y: 50, width: 1600, height: 1000)),
        WindowInfo(id: 12, owner: "Google Chrome", pid: 100, title: "Docs", bounds: CGRect(x: -1700, y: 300, width: 1200, height: 800)),
        WindowInfo(id: 13, owner: "Slack", pid: 200, title: "", bounds: CGRect(x: 1800, y: 900, width: 700, height: 500)),
    ]

    func screens() -> [ScreenInfo] { screenList }
    func windows() -> [WindowInfo] { windowList }
}

@MainActor
final class ScreenPointerTests: XCTestCase {
    private func makeModel(_ env: FakeScreenEnvironment? = nil) -> OverlayModel {
        OverlayModel(startServices: false, autoClaimDAW: false, screenEnvironment: env ?? FakeScreenEnvironment())
    }

    private func json(_ response: Response) throws -> [String: Any] {
        guard case .json(let value) = response, let obj = value as? [String: Any] else {
            XCTFail("expected JSON object, got \(response.text())")
            return [:]
        }
        return obj
    }

    private func markers(_ response: Response) throws -> [[String: Any]] {
        try XCTUnwrap(json(response)["screenMarkers"] as? [[String: Any]])
    }

    func testPointCommandParsingAcceptsFlagsAndRejectsMalformedInput() {
        guard case .success(.point(let request)) = Command.parse(#"point 12.5 40 --box 30x20 --window "Google Chrome" --px --text "Kick here" --color cyan --add"#) else {
            return XCTFail("expected point command")
        }
        XCTAssertEqual(request, PointRequest(x: 12.5, y: 40, boxWidth: 30, boxHeight: 20, window: "Google Chrome", pixels: true, text: "Kick here", color: "cyan", add: true))

        guard case .success(.point(let negative)) = Command.parse("point -800 400") else {
            return XCTFail("negative global coordinates address displays left of the primary")
        }
        XCTAssertEqual(negative.x, -800)
        XCTAssertEqual(negative.color, "yellow")
        XCTAssertFalse(negative.add)

        XCTAssertEqual(try? Command.parse("point clear").get(), .pointClear)
        XCTAssertEqual(try? Command.parse("windows").get(), .windows(nil))
        XCTAssertEqual(try? Command.parse("windows chrome").get(), .windows("chrome"))

        let failures: [(String, String)] = [
            ("point", "usage: point"),
            ("point 10", "usage: point"),
            ("point 10 20 30", "usage: point"),
            ("point ten 20", "usage: point"),
            ("point 10 20 --box 30", "--box expects"),
            ("point 10 20 --box 0x20", "--box expects"),
            ("point 10 20 --box", "--box requires a value"),
            ("point 10 20 --window", "--window requires a value"),
            (#"point 10 20 --window " ""#, "--window requires an app name"),
            ("point 10 20 --text", "--text requires a value"),
            ("point 10 20 --color", "--color requires a value"),
            ("point 10 20 --color nope", "unknown color: nope"),
            ("point 10 20 --px", "--px needs --window"),
            ("point 10 20 --bogus", "unknown option: --bogus"),
            ("windows a b", "usage: windows"),
        ]
        for (line, message) in failures {
            guard case .failure(let err) = Command.parse(line) else {
                XCTFail("expected failure for \(line)")
                continue
            }
            XCTAssertTrue(err.localizedDescription.contains(message), "\(line): \(err.localizedDescription)")
        }
    }

    func testPointResolvesGlobalWindowRelativeAndScreenshotPixelCoordinates() throws {
        let model = makeModel()

        // Global points on the primary display.
        let global = try markers(model.handle("point 300 200 --text Hi"))
        XCTAssertEqual(global.count, 1)
        XCTAssertEqual(global[0]["kind"] as? String, "point")
        XCTAssertEqual(global[0]["rect"] as? [String: Double], ["x": 300, "y": 200, "width": 0, "height": 0])
        XCTAssertEqual(global[0]["text"] as? String, "Hi")
        XCTAssertNil(global[0]["window"])

        // Window-relative points pick the frontmost matching window (case-insensitive owner match).
        let relative = try markers(model.handle("point 20 30 --window chrome --box 40x10"))
        XCTAssertEqual(relative.count, 1, "point without --add replaces earlier markers")
        XCTAssertEqual(relative[0]["kind"] as? String, "box")
        XCTAssertEqual(relative[0]["rect"] as? [String: Double], ["x": 120, "y": 80, "width": 40, "height": 10])
        let window = try XCTUnwrap(relative[0]["window"] as? [String: Any])
        XCTAssertEqual(window["id"] as? Int, 11)

        // Screenshot pixels are divided by the scale of the window's display.
        let pixels = try markers(model.handle("point 200 100 --window 12 --px --box 80x40"))
        XCTAssertEqual(pixels[0]["rect"] as? [String: Double], ["x": -1600, "y": 350, "width": 40, "height": 20])

        // Global points on the secondary display to the left.
        let left = try markers(model.handle("point -900 600"))
        XCTAssertEqual(left[0]["rect"] as? [String: Double], ["x": -900, "y": 600, "width": 0, "height": 0])
    }

    func testPointRejectsMissingWindowsAndTargetsOffWindowOrDisplay() {
        let env = FakeScreenEnvironment()
        let model = makeModel(env)

        XCTAssertTrue(model.handle("point 10 10 --window Bitwig").text().contains("no on-screen window matches Bitwig"))
        XCTAssertTrue(model.handle("point 10 10 --window 999").text().contains("no on-screen window matches 999"))
        XCTAssertTrue(model.handle("point 1700 10 --window chrome").text().contains("outside window 11 (1600x1000 points); pass --px"))
        XCTAssertTrue(model.handle("point 4000 10 --window chrome --px").text().contains("outside window 11 (1600x1000 points)"))
        XCTAssertFalse(model.handle("point 4000 10 --window chrome --px").text().contains("pass --px"))
        XCTAssertTrue(model.handle("point 5000 5000").text().contains("target is not on any display"))
        XCTAssertTrue(model.handle("point -100 50").text().contains("target is not on any display"), "gap above the secondary display")

        env.windowList.append(WindowInfo(id: 20, owner: "Ghost", pid: 300, title: "", bounds: CGRect(x: 9000, y: 9000, width: 100, height: 100)))
        XCTAssertTrue(model.handle("point 1 1 --window ghost --px").text().contains("window 20 is not on any display"))
        XCTAssertTrue(model.screenMarkers.isEmpty, "failed points leave markers untouched")
    }

    func testAddNumbersMarkersAndClearCommandsRemoveThem() throws {
        let model = makeModel()
        XCTAssertEqual(try markers(model.handle("point 100 100")).count, 1)
        for x in [200, 300, 400] {
            _ = model.handle("point \(x) 100 --add --color cyan")
        }
        XCTAssertEqual(model.screenMarkers.map(\.number), [1, 2, 3, 4])
        XCTAssertEqual(model.screenMarkers.last?.rgb, APC64Palette.parseRGBBytes("cyan"))

        let state = model.stateJSON()
        XCTAssertEqual((state["screenMarkers"] as? [[String: Any]])?.count, 4)

        XCTAssertEqual(model.handle("point clear").text(), "ok")
        XCTAssertTrue(model.screenMarkers.isEmpty)
        XCTAssertNil(model.stateJSON()["screenMarkers"])

        _ = model.handle("point 100 100")
        _ = model.handle("show play --text Play")
        XCTAssertEqual(model.handle("clear").text(), "ok")
        XCTAssertTrue(model.screenMarkers.isEmpty, "clear removes HUD cues and screen markers together")
        XCTAssertNil(model.sequence)

        _ = model.handle("point 10 10")
        for i in 2...PointerResolution.maxMarkers {
            _ = model.handle("point \(i * 10) 10 --add")
        }
        XCTAssertEqual(model.screenMarkers.count, PointerResolution.maxMarkers)
        XCTAssertTrue(model.handle("point 500 10 --add").text().contains("at most 16 screen markers"))
        XCTAssertEqual(try markers(model.handle("point 500 10")).count, 1, "replacing is always allowed")
    }

    func testWindowsCommandListsAndFiltersWindowsWithDisplayScale() throws {
        let env = FakeScreenEnvironment()
        let model = makeModel(env)

        guard case .json(let all) = model.handle("windows"), let list = all as? [[String: Any]] else {
            return XCTFail("expected window list")
        }
        XCTAssertEqual(list.map { $0["id"] as? Int }, [11, 12, 13])
        XCTAssertEqual(list[0]["title"] as? String, "openDAW")
        XCTAssertNil(list[2]["title"], "untitled windows omit the title")
        XCTAssertEqual(list[0]["scale"] as? Double, 2)
        XCTAssertEqual(list[1]["bounds"] as? [String: Double], ["x": -1700, "y": 300, "width": 1200, "height": 800])

        guard case .json(let chrome) = model.handle("windows CHROME"), let chromeList = chrome as? [[String: Any]] else {
            return XCTFail("expected filtered list")
        }
        XCTAssertEqual(chromeList.count, 2)

        guard case .json(let byID) = model.handle("windows 13"), let idList = byID as? [[String: Any]] else {
            return XCTFail("expected id-filtered list")
        }
        XCTAssertEqual(idList.map { $0["owner"] as? String }, ["Slack"])

        env.windowList = [WindowInfo(id: 30, owner: "Offscreen", pid: 1, title: "", bounds: CGRect(x: 9000, y: 9000, width: 50, height: 50))]
        guard case .json(let off) = model.handle("windows"), let offList = off as? [[String: Any]] else {
            return XCTFail("expected list")
        }
        XCTAssertNil(offList[0]["scale"], "windows on no display report no scale")
    }

    func testLayoutPrefersBelowRightAndFlipsAwayFromScreenEdges() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let size = CGSize(width: 160, height: 36)

        let centre = PointerLayout.make(target: CGRect(x: 400, y: 300, width: 0, height: 0), labelSize: size, screen: screen)
        XCTAssertEqual(centre.direction, .fromBottomRight)
        XCTAssertGreaterThan(centre.tail.x, centre.tip.x)
        XCTAssertGreaterThan(centre.tail.y, centre.tip.y)

        let bottomRight = PointerLayout.make(target: CGRect(x: 950, y: 760, width: 20, height: 20), labelSize: size, screen: screen)
        XCTAssertEqual(bottomRight.direction, .fromTopLeft)
        XCTAssertEqual(bottomRight.tip.x, 950 - 4 / sqrt(2), accuracy: 0.001, "diagonal box arrows point at the nearest corner")
        XCTAssertEqual(bottomRight.tip.y, 760 - 4 / sqrt(2), accuracy: 0.001)

        let side = PointerLayout.make(
            target: CGRect(x: 400, y: 300, width: 40, height: 20),
            labelSize: size,
            screen: screen,
            avoiding: [CGRect(x: 0, y: 0, width: 1000, height: 296), CGRect(x: 0, y: 324, width: 1000, height: 476), CGRect(x: 0, y: 296, width: 396, height: 28)]
        )
        XCTAssertEqual(side.direction, .fromRight)
        XCTAssertEqual(side.tip, CGPoint(x: 444, y: 310), "horizontal box arrows end at the middle of the side edge")
        XCTAssertTrue(screen.contains(bottomRight.label))

        let bottomLeft = PointerLayout.make(target: CGRect(x: 950, y: 100, width: 0, height: 0), labelSize: size, screen: screen)
        XCTAssertEqual(bottomLeft.direction, .fromBottomLeft)

        let topRight = PointerLayout.make(target: CGRect(x: 20, y: 760, width: 0, height: 0), labelSize: size, screen: screen)
        XCTAssertEqual(topRight.direction, .fromTopRight)

        // Straight-on arrows end at the middle of the box edge with a centred label.
        let straight = PointerLayout.make(
            target: CGRect(x: 400, y: 300, width: 40, height: 20),
            labelSize: size,
            screen: screen,
            avoiding: [
                CGRect(x: 0, y: 0, width: 1000, height: 290), // everything above
                CGRect(x: 0, y: 290, width: 390, height: 50), // left of the box
                CGRect(x: 450, y: 290, width: 550, height: 50), // right of the box
                CGRect(x: 0, y: 340, width: 330, height: 460), // lower-left diagonal
                CGRect(x: 510, y: 340, width: 490, height: 460), // lower-right diagonal
            ]
        )
        XCTAssertEqual(straight.direction, .fromBelow)
        XCTAssertEqual(straight.tip, CGPoint(x: 420, y: 324))
        XCTAssertEqual(straight.label.midX, 420, accuracy: 0.001)

        // Nothing fits: the label is clamped inside the screen.
        let tiny = CGRect(x: 0, y: 0, width: 200, height: 120)
        let clamped = PointerLayout.make(target: CGRect(x: 100, y: 60, width: 0, height: 0), labelSize: CGSize(width: 180, height: 40), screen: tiny)
        XCTAssertGreaterThanOrEqual(clamped.label.minX, 8)
        XCTAssertLessThanOrEqual(clamped.label.maxX, 192)
        XCTAssertGreaterThanOrEqual(clamped.label.minY, 8)
        XCTAssertLessThanOrEqual(clamped.label.maxY, 112)
    }

    func testLayoutKeepsAdjacentMarkerLabelsApart() {
        let screen = CGRect(x: 0, y: 0, width: 1600, height: 1000)
        let size = PointerLayout.labelSize("Kick", number: 1)
        let items = (0..<4).map { i in (target: CGRect(x: 500 + CGFloat(i) * 90, y: 400, width: 36, height: 24), labelSize: size) }
        let layouts = PointerLayout.makeAll(items, screen: screen)
        XCTAssertEqual(layouts.count, 4)
        for i in 0..<4 {
            for j in 0..<4 where i != j {
                XCTAssertTrue(layouts[i].label.intersection(layouts[j].label).isNull, "labels \(i) and \(j) overlap")
                XCTAssertTrue(layouts[i].label.intersection(items[j].target).isNull, "label \(i) covers target \(j)")
            }
        }

        // 16th-note grid cells ~22 points apart: labels stay apart and arrows never cross.
        let tight = (0..<4).map { i in (target: CGRect(x: 600 + CGFloat(i) * 22, y: 500, width: 18, height: 14), labelSize: size) }
        let tightLayouts = PointerLayout.makeAll(tight, screen: screen)
        XCTAssertEqual(tightLayouts.first?.direction, .fromBottomLeft, "the row's outer cells fan outward")
        XCTAssertEqual(tightLayouts.last?.direction, .fromBottomRight)
        for i in 0..<4 {
            let nearest = tight.indices.min { a, b in
                hypot(tight[a].target.midX - tightLayouts[i].tip.x, tight[a].target.midY - tightLayouts[i].tip.y)
                    < hypot(tight[b].target.midX - tightLayouts[i].tip.x, tight[b].target.midY - tightLayouts[i].tip.y)
            }
            XCTAssertEqual(nearest, i, "arrow \(i) tip is closest to its own cell, not a junction")
        }
        for i in 0..<4 {
            XCTAssertTrue(screen.insetBy(dx: 8, dy: 8).contains(tightLayouts[i].label), "label \(i) on screen")
            for j in 0..<4 where i != j {
                XCTAssertTrue(tightLayouts[i].label.intersection(tightLayouts[j].label).isNull, "tight labels \(i) and \(j) overlap")
                XCTAssertTrue(tightLayouts[i].label.intersection(tight[j].target).isNull, "tight label \(i) covers target \(j)")
                XCTAssertFalse(
                    PointerLayout.segmentsCross(tightLayouts[i].tail, tightLayouts[i].tip, tightLayouts[j].tail, tightLayouts[j].tip),
                    "arrows \(i) and \(j) cross"
                )
            }
        }

        // A point marker in the default arrow path forces the neighbour to another direction.
        let blocked = PointerLayout.makeAll([
            (target: CGRect(x: 400, y: 400, width: 0, height: 0), labelSize: size),
            (target: CGRect(x: 470, y: 470, width: 0, height: 0), labelSize: size),
        ], screen: screen)
        XCTAssertNotEqual(blocked[0].direction, .fromBottomRight)
    }

    func testDirectionPreferenceFacesAwayFromNeighbours() {
        let origin = CGPoint(x: 500, y: 500)
        XCTAssertEqual(PointerLayout.directions(awayFrom: [], at: origin), PointerLayout.Direction.allCases)
        XCTAssertEqual(PointerLayout.directions(awayFrom: [origin], at: origin), PointerLayout.Direction.allCases, "coincident neighbours give no side")

        let rightNeighbour = PointerLayout.directions(awayFrom: [CGPoint(x: 540, y: 502)], at: origin)
        XCTAssertEqual(Array(rightNeighbour.prefix(5)), [.fromBottomLeft, .fromTopLeft, .fromSteepBottomLeft, .fromSteepTopLeft, .fromLeft])
        XCTAssertEqual(rightNeighbour.count, PointerLayout.Direction.allCases.count)

        let upperLeftNeighbour = PointerLayout.directions(awayFrom: [CGPoint(x: 460, y: 460)], at: origin)
        XCTAssertEqual(upperLeftNeighbour.first, .fromBottomRight)
        XCTAssertEqual(upperLeftNeighbour[1], .fromSteepBottomRight)
    }

    func testLabelSizingAndSegmentIntersection() {
        XCTAssertEqual(PointerLayout.labelSize(nil, number: nil), .zero)
        let short = PointerLayout.labelSize("Kick", number: nil)
        let numbered = PointerLayout.labelSize("Kick", number: 3)
        XCTAssertGreaterThan(numbered.width, short.width)
        let long = PointerLayout.labelSize(String(repeating: "Double-click the empty square ", count: 4), number: nil)
        XCTAssertLessThanOrEqual(long.width, PointerLayout.labelMaxWidth)
        XCTAssertGreaterThan(long.height, short.height, "long labels wrap instead of growing past the max width")

        XCTAssertEqual(PointerLayout.labelText("Kick", number: 2), "2  Kick")
        XCTAssertTrue(PointerLayout.labelFont.isFixedPitch || PointerLayout.labelFont.familyName?.hasPrefix("Maple Mono") == true)

        XCTAssertTrue(PointerLayout.segmentsCross(CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 10), CGPoint(x: 0, y: 10), CGPoint(x: 10, y: 0)))
        XCTAssertFalse(PointerLayout.segmentsCross(CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0), CGPoint(x: 0, y: 5), CGPoint(x: 10, y: 5)))

        let rect = CGRect(x: 10, y: 10, width: 10, height: 10)
        XCTAssertTrue(PointerLayout.segmentIntersects(CGPoint(x: 0, y: 0), CGPoint(x: 30, y: 30), rect))
        XCTAssertFalse(PointerLayout.segmentIntersects(CGPoint(x: 0, y: 40), CGPoint(x: 40, y: 40), rect))
    }

    func testArrowShapeDrawsShaftAndHeadEndingAtTip() {
        let path = ArrowShape(tail: CGPoint(x: 100, y: 100), tip: CGPoint(x: 10, y: 10)).path(in: .zero)
        let bounds = path.boundingRect
        XCTAssertEqual(bounds.minX, 10, accuracy: 0.001)
        XCTAssertEqual(bounds.maxX, 100, accuracy: 0.001)
        XCTAssertFalse(path.isEmpty)

        let point = ArrowShape.Style(target: CGRect(x: 0, y: 0, width: 0, height: 0))
        XCTAssertEqual(point, ArrowShape.Style(target: CGRect(x: 0, y: 0, width: 200, height: 60)))
        XCTAssertEqual(point.head, 22)
        let cell = ArrowShape.Style(target: CGRect(x: 0, y: 0, width: 18, height: 14))
        XCTAssertEqual(cell.head, 14 * 0.85, accuracy: 0.001)
        XCTAssertEqual(cell.lineWidth, 4)
        XCTAssertEqual(ArrowShape.Style(target: CGRect(x: 0, y: 0, width: 6, height: 6)).head, 10)

        // The head's spread stays within the head length, so a cell-sized head fits the cell.
        let small = ArrowShape(tail: CGPoint(x: 0, y: 100), tip: CGPoint(x: 0, y: 0), head: cell.head).path(in: .zero)
        XCTAssertLessThanOrEqual(small.boundingRect.width, cell.head)
    }

    func testControllerShowsOneClickThroughWindowPerDisplayWithMarkers() {
        _ = NSApplication.shared
        let model = makeModel()
        let controller = ScreenPointerController(model: model)
        XCTAssertTrue(controller.visibleFrames.isEmpty)

        _ = model.handle("point 300 300")
        XCTAssertEqual(controller.visibleFrames, [CGRect(x: 0, y: 0, width: 2560, height: 1440)])

        _ = model.handle("point -900 600 --add")
        XCTAssertEqual(Set(controller.visibleFrames.map(\.minX)), [0, -1728])

        _ = model.handle("point -900 600")
        XCTAssertEqual(controller.visibleFrames.map(\.minX), [-1728], "windows close on displays without markers")

        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        XCTAssertEqual(controller.visibleFrames.map(\.minX), [-1728], "display changes rebuild windows")

        _ = model.handle("clear")
        XCTAssertTrue(controller.visibleFrames.isEmpty)
    }

    func testHidingAMarkerRemovesItFromDisplayAndReportsAnEvent() throws {
        let model = makeModel()
        _ = model.handle("point 300 300 --box 40x20 --text One")
        _ = model.handle("point 600 300 --text Two --add")
        let before = model.stateJSON()["latestSeq"] as? Int ?? 0

        model.hideScreenMarker(number: 2)
        XCTAssertEqual(model.screenMarkers.map(\.hidden), [false, true])
        let markersJSON = try XCTUnwrap(model.stateJSON()["screenMarkers"] as? [[String: Any]])
        XCTAssertEqual(markersJSON.map { $0["hidden"] as? Bool }, [false, true])
        let event = try XCTUnwrap(model.events.first)
        XCTAssertEqual(event.kind, "marker-hidden")
        XCTAssertEqual(event.value, 2)
        XCTAssertEqual(event.seq, before + 1)

        model.hideScreenMarker(number: 2)
        model.hideScreenMarker(number: 9)
        XCTAssertEqual(model.stateJSON()["latestSeq"] as? Int, before + 1, "repeat and unknown hides emit nothing")

        let frame = CGRect(x: 0, y: 0, width: 2560, height: 1440)
        XCTAssertEqual(ScreenPointerPlacement.place(model.screenMarkers, screenFrame: frame).map(\.marker.number), [1], "hidden markers are not drawn")
    }

    func testMarkerHitTestCoversRingBoxArrowAndLabelOnly() throws {
        let model = makeModel()
        _ = model.handle("point 300 300 --box 40x20 --text Box")
        _ = model.handle("point 900 600 --text Ring --add")
        let placed = ScreenPointerPlacement.place(model.screenMarkers, screenFrame: CGRect(x: 0, y: 0, width: 2560, height: 1440))
        let box = placed[0]
        let ring = placed[1]

        XCTAssertTrue(box.contains(CGPoint(x: 320, y: 310)), "inside the box")
        XCTAssertTrue(box.contains(CGPoint(x: 297, y: 297)), "on the box outline")
        XCTAssertTrue(box.contains(CGPoint(x: box.layout.label.midX, y: box.layout.label.midY)), "on the label")
        let mid = CGPoint(x: (box.layout.tail.x + box.layout.tip.x) / 2, y: (box.layout.tail.y + box.layout.tip.y) / 2)
        XCTAssertTrue(box.contains(CGPoint(x: mid.x + 6, y: mid.y - 6)), "within the arrow's hit slop")
        XCTAssertFalse(box.contains(CGPoint(x: mid.x + 20, y: mid.y - 20)), "beside the arrow")
        XCTAssertFalse(box.contains(CGPoint(x: 100, y: 100)))

        XCTAssertTrue(ring.contains(CGPoint(x: 900 + PointerLayout.ringExtent - 1, y: 600)), "on the pulsed ring")
        XCTAssertFalse(ring.contains(CGPoint(x: 900 - PointerLayout.ringExtent - 30, y: 600 - PointerLayout.ringExtent - 30)))

        XCTAssertEqual(ScreenPointerPlacement.marker(at: CGPoint(x: 900, y: 600), in: placed), 2)
        XCTAssertNil(ScreenPointerPlacement.marker(at: CGPoint(x: 5, y: 5), in: placed))
        XCTAssertEqual(PlacedMarker.distance(from: CGPoint(x: 5, y: 5), toSegment: CGPoint(x: 1, y: 1), CGPoint(x: 1, y: 1)), hypot(4, 4), accuracy: 0.001)
    }

    func testOverlayPassesClicksThroughExceptOnMarkersAndClickHidesWholeMarker() throws {
        _ = NSApplication.shared
        let env = FakeScreenEnvironment()
        let model = makeModel(env)
        let controller = ScreenPointerController(model: model)
        XCTAssertFalse(controller.isMonitoringMouse)

        _ = model.handle("point 300 300 --box 40x20 --text Kick")
        _ = model.handle("point 1200 700 --text Snare --add")
        XCTAssertTrue(controller.isMonitoringMouse)
        let primary = env.screenList[0].frame
        let placed = ScreenPointerPlacement.place(model.screenMarkers, screenFrame: primary)
        let label = placed[0].layout.label
        func cocoa(_ p: CGPoint) -> NSPoint { NSPoint(x: p.x, y: primary.height - p.y) }

        for point in [CGPoint(x: label.midX, y: label.midY), CGPoint(x: 320, y: 310)] {
            controller.updateMouse(at: cocoa(point))
            XCTAssertTrue(controller.acceptsClick(atGlobal: point), "markers take clicks at \(point)")
        }
        controller.updateMouse(at: cocoa(CGPoint(x: 100, y: 1000)))
        XCTAssertFalse(controller.acceptsClick(atGlobal: CGPoint(x: 100, y: 1000)), "empty screen stays click-through")

        XCTAssertNil(controller.click(atGlobal: CGPoint(x: 100, y: 1000)))
        XCTAssertEqual(controller.click(atGlobal: CGPoint(x: 320, y: 310)), 1, "clicking the box hides marker 1")
        XCTAssertEqual(model.screenMarkers.map(\.hidden), [true, false])
        XCTAssertFalse(controller.acceptsClick(atGlobal: CGPoint(x: label.midX, y: label.midY)), "its label went with it")
        XCTAssertTrue(controller.isMonitoringMouse, "marker 2 is still visible")

        let snareLabel = try XCTUnwrap(ScreenPointerPlacement.place(model.screenMarkers, screenFrame: primary).first?.layout.label)
        XCTAssertEqual(controller.click(atGlobal: CGPoint(x: snareLabel.midX, y: snareLabel.midY)), 2, "clicking a label hides its marker")
        XCTAssertTrue(controller.visibleFrames.isEmpty, "no visible markers, no overlay")
        XCTAssertFalse(controller.isMonitoringMouse, "no markers, no cursor monitoring")
    }

    func testOverlayPanelNeverTakesFocusAndAcceptsTheFirstClick() {
        _ = NSApplication.shared
        let panel = ScreenPointerWindow(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)
        let view = ScreenPointerHostingView(rootView: ScreenPointerView(markers: [], screenFrame: CGRect(x: 0, y: 0, width: 10, height: 10)))
        XCTAssertTrue(view.acceptsFirstMouse(for: nil))
        view.onHide(1) // default handler is a no-op
    }

    func testWindowSpanningDisplaysUsesTheScaleOfTheDisplayHoldingMostOfIt() throws {
        let env = FakeScreenEnvironment()
        env.screenList[1] = ScreenInfo(frame: CGRect(x: -1728, y: 200, width: 1728, height: 1117), scale: 1)
        env.windowList = [WindowInfo(id: 40, owner: "Wide", pid: 1, title: "", bounds: CGRect(x: -400, y: 300, width: 1000, height: 400))]
        let model = makeModel(env)
        let marker = try XCTUnwrap(try markers(model.handle("point 200 100 --window wide --px")).first)
        XCTAssertEqual(marker["rect"] as? [String: Double], ["x": -300, "y": 350, "width": 0, "height": 0], "60% on the 2x primary display")
        guard case .json(let list) = model.handle("windows wide"), let rows = list as? [[String: Any]] else {
            return XCTFail("expected window list")
        }
        XCTAssertEqual(rows.first?["scale"] as? Double, 2)
    }

    func testControllerToleratesHavingNoDisplays() {
        _ = NSApplication.shared
        let env = FakeScreenEnvironment()
        let model = makeModel(env)
        let controller = ScreenPointerController(model: model)
        _ = model.handle("point 300 300 --text Gone")
        env.screenList = []
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        XCTAssertTrue(controller.visibleFrames.isEmpty)
        XCTAssertFalse(controller.acceptsClick(atGlobal: CGPoint(x: 300, y: 300)))
        XCTAssertNil(controller.click(atGlobal: CGPoint(x: 300, y: 300)))
        XCTAssertFalse(controller.isMonitoringMouse)
    }

    func testSystemEnvironmentReportsConsistentDisplaysAndForeignWindows() {
        let env = SystemScreenEnvironment()
        let screens = env.screens()
        if let primary = screens.first {
            XCTAssertEqual(primary.frame.origin, .zero, "global coordinates start at the primary display's top-left")
            XCTAssertGreaterThanOrEqual(primary.scale, 1)
        }
        let ownPID = Int(ProcessInfo.processInfo.processIdentifier)
        for window in env.windows() {
            XCTAssertNotEqual(window.pid, ownPID)
            XCTAssertGreaterThanOrEqual(window.bounds.width, 40)
        }
    }

    func testRenderScreenPointerSnapshotWhenRequested() throws {
        guard let dir = ProcessInfo.processInfo.environment["APC64_SNAPSHOT_DIR"], !dir.isEmpty else {
            return
        }
        _ = NSApplication.shared
        let env = FakeScreenEnvironment()
        env.screenList = [ScreenInfo(frame: CGRect(x: 0, y: 0, width: 1100, height: 560), scale: 2)]
        let model = makeModel(env)
        _ = model.handle(#"point 120 140 --box 36x24 --text "Kick""#)
        for x in [210, 300, 390] {
            _ = model.handle(#"point \#(x) 140 --box 36x24 --text "Kick" --add"#)
        }
        _ = model.handle(#"point 760 120 --text "Click the triangle to preview the kick" --color cyan --add"#)
        _ = model.handle(#"point 1068 528 --text "Edge: arrow flips inward" --color magenta --add"#)

        let outputURL = URL(fileURLWithPath: dir, isDirectory: true)
        try FileManager.default.createDirectory(at: outputURL, withIntermediateDirectories: true)
        try renderPointer(model.screenMarkers, frame: env.screenList[0].frame, to: outputURL.appendingPathComponent("06-screen-pointer.png"))

        // 16th-note grid: four 18x14 cells 22 points apart, drawn over a cell grid backdrop.
        env.screenList = [ScreenInfo(frame: CGRect(x: 0, y: 0, width: 640, height: 420), scale: 2)]
        _ = model.handle(#"point 250 200 --box 18x14 --text "Kick""#)
        for x in [272, 294, 316] {
            _ = model.handle(#"point \#(x) 200 --box 18x14 --text "Kick" --add"#)
        }
        let grid = Canvas { context, size in
            for col in stride(from: CGFloat(30), to: size.width - 30, by: 22) {
                for row in stride(from: CGFloat(150), to: 280, by: 18) {
                    context.fill(Path(roundedRect: CGRect(x: col, y: row, width: 18, height: 14), cornerRadius: 2), with: .color(Color(white: 0.32)))
                }
            }
        }
        try renderPointer(model.screenMarkers, frame: env.screenList[0].frame, backdrop: AnyView(grid), to: outputURL.appendingPathComponent("07-screen-pointer-tight.png"))
    }

    private func renderPointer(_ markers: [ScreenMarker], frame: CGRect, backdrop: AnyView? = nil, to url: URL) throws {
        let view = ZStack {
            LinearGradient(colors: [Color(white: 0.16), Color(white: 0.24)], startPoint: .top, endPoint: .bottom)
            backdrop
            ScreenPointerView(markers: markers, screenFrame: frame)
        }
        let hosting = NSHostingView(rootView: view.frame(width: frame.width, height: frame.height))
        hosting.frame = NSRect(origin: .zero, size: frame.size)
        let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: url)
    }
}
