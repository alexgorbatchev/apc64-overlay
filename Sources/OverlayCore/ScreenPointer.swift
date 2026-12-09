import AppKit
import Combine
import CoreGraphics
import Foundation
import SwiftUI

// MARK: - Coordinates and environment

/// Rectangles in this file use macOS global display coordinates: origin at the top-left
/// corner of the primary display, y growing downward, measured in points. These match
/// `CGWindowListCopyWindowInfo` bounds and logical `screencapture` coordinates.
public struct ScreenInfo: Equatable {
    public let frame: CGRect
    public let scale: CGFloat
}

public struct WindowInfo: Equatable {
    public let id: Int
    public let owner: String
    public let pid: Int
    public let title: String
    public let bounds: CGRect

    public func jsonObject(scale: CGFloat?) -> [String: Any] {
        var obj: [String: Any] = [
            "id": id,
            "owner": owner,
            "pid": pid,
            "bounds": ScreenPointerJSON.rect(bounds),
        ]
        if !title.isEmpty {
            obj["title"] = title
        }
        if let scale {
            obj["scale"] = Double(scale)
        }
        return obj
    }
}

/// Read access to displays and on-screen windows, injectable so pointer resolution is testable.
@MainActor
public protocol ScreenEnvironment: AnyObject {
    func screens() -> [ScreenInfo]
    /// On-screen, normal-layer windows of other processes, ordered front to back.
    func windows() -> [WindowInfo]
}

extension ScreenEnvironment {
    public func screen(containing point: CGPoint) -> ScreenInfo? {
        screens().first { $0.frame.contains(point) }
    }

    public func screen(bestFor rect: CGRect) -> ScreenInfo? {
        let candidates = screens().map { ($0, $0.frame.intersection(rect)) }
            .filter { !$0.1.isNull && $0.1.width > 0 && $0.1.height > 0 }
        return candidates.max { $0.1.width * $0.1.height < $1.1.width * $1.1.height }?.0
    }

    /// Frontmost window whose owner name contains `query` (case-insensitive), or whose
    /// window ID equals `query` when it is numeric.
    public func window(matching query: String) -> WindowInfo? {
        let all = windows()
        if let id = Int(query) {
            return all.first { $0.id == id }
        }
        let needle = query.lowercased()
        return all.first { $0.owner.lowercased().contains(needle) }
    }
}

@MainActor
public final class SystemScreenEnvironment: ScreenEnvironment {
    public init() {}

    public func screens() -> [ScreenInfo] {
        let screens = NSScreen.screens
        guard let primary = screens.first else { return [] }
        let primaryHeight = primary.frame.height
        return screens.map { screen in
            let f = screen.frame
            return ScreenInfo(
                frame: CGRect(x: f.minX, y: primaryHeight - f.maxY, width: f.width, height: f.height),
                scale: screen.backingScaleFactor
            )
        }
    }

    public func windows() -> [WindowInfo] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        let ownPID = Int(ProcessInfo.processInfo.processIdentifier)
        return list.compactMap { entry -> WindowInfo? in
            guard (entry[kCGWindowLayer as String] as? Int) == 0,
                  let id = entry[kCGWindowNumber as String] as? Int,
                  let pid = entry[kCGWindowOwnerPID as String] as? Int,
                  pid != ownPID,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  bounds.width >= 40, bounds.height >= 40 else {
                return nil
            }
            return WindowInfo(
                id: id,
                owner: entry[kCGWindowOwnerName as String] as? String ?? "",
                pid: pid,
                title: entry[kCGWindowName as String] as? String ?? "",
                bounds: bounds
            )
        }
    }
}

// MARK: - Requests and markers

/// Parsed `point` command arguments before they are resolved against real displays.
public struct PointRequest: Equatable {
    public var x: Double
    public var y: Double
    public var boxWidth: Double?
    public var boxHeight: Double?
    public var window: String?
    public var pixels = false
    public var text: String?
    public var color = "yellow"
    public var add = false

    public static let usage = "usage: point <x> <y> [--box <W>x<H>] [--window <app|window-id>] [--px] [--text <t>] [--color <c>] [--add] | point clear"

    public static func parse(_ args: [String], catalog: DeviceCatalog) -> Result<PointRequest, Error> {
        var positional: [String] = []
        var request = PointRequest(x: 0, y: 0)
        var i = 0
        func value(_ flag: String) -> Result<String, Error> {
            guard i + 1 < args.count else { return .failure(CmdError("\(flag) requires a value")) }
            i += 1
            return .success(args[i])
        }
        while i < args.count {
            let arg = args[i]
            switch arg {
            case "--box":
                switch value(arg) {
                case .failure(let err): return .failure(err)
                case .success(let raw):
                    let parts = raw.lowercased().split(separator: "x", omittingEmptySubsequences: false)
                    guard parts.count == 2, let w = Double(parts[0]), let h = Double(parts[1]), w > 0, h > 0 else {
                        return .failure(CmdError("--box expects <W>x<H> with positive sizes, got \(raw)"))
                    }
                    request.boxWidth = w
                    request.boxHeight = h
                }
            case "--window":
                switch value(arg) {
                case .failure(let err): return .failure(err)
                case .success(let raw):
                    let trimmed = raw.trimmingCharacters(in: .whitespaces)
                    guard !trimmed.isEmpty else { return .failure(CmdError("--window requires an app name or window ID")) }
                    request.window = trimmed
                }
            case "--text":
                switch value(arg) {
                case .failure(let err): return .failure(err)
                case .success(let raw): request.text = raw
                }
            case "--color":
                switch value(arg) {
                case .failure(let err): return .failure(err)
                case .success(let raw):
                    guard catalog.rgb(forColor: raw) != nil else {
                        return .failure(CmdError("unknown color: \(raw)"))
                    }
                    request.color = raw
                }
            case "--px":
                request.pixels = true
            case "--add":
                request.add = true
            default:
                if arg.hasPrefix("--") {
                    return .failure(CmdError("unknown option: \(arg)"))
                }
                positional.append(arg)
            }
            i += 1
        }
        guard positional.count == 2, let x = Double(positional[0]), let y = Double(positional[1]),
              x.isFinite, y.isFinite else {
            return .failure(CmdError(usage))
        }
        guard !request.pixels || request.window != nil else {
            return .failure(CmdError("--px needs --window (pixels are measured in that window's screenshot)"))
        }
        request.x = x
        request.y = y
        return .success(request)
    }
}

/// A resolved on-screen marker in global display points.
public struct ScreenMarker: Equatable {
    public var number: Int
    /// Target rectangle; zero size for a point marker.
    public var rect: CGRect
    public var text: String?
    public var color: String
    public var rgb: [UInt8]
    public var window: WindowInfo?
    /// The user clicked the marker away; it is no longer drawn.
    public var hidden = false

    public var isPoint: Bool { rect.width == 0 && rect.height == 0 }

    public func jsonObject() -> [String: Any] {
        var obj: [String: Any] = [
            "number": number,
            "kind": isPoint ? "point" : "box",
            "rect": ScreenPointerJSON.rect(rect),
            "color": color,
            "hidden": hidden,
        ]
        if let text {
            obj["text"] = text
        }
        if let window {
            obj["window"] = ["id": window.id, "owner": window.owner, "bounds": ScreenPointerJSON.rect(window.bounds)]
        }
        return obj
    }
}

public enum ScreenPointerJSON {
    /// Rect rounded to 0.1 point. Decimal numbers keep JSON output free of binary float noise
    /// (`90.6`, not `90.599999999999994`).
    public static func rect(_ r: CGRect) -> [String: NSNumber] {
        func round(_ v: CGFloat) -> NSNumber {
            let tenths = (Double(v) * 10).rounded()
            if tenths.truncatingRemainder(dividingBy: 10) == 0 {
                return NSNumber(value: Int(tenths / 10))
            }
            return NSDecimalNumber(mantissa: UInt64(abs(tenths)), exponent: -1, isNegative: tenths < 0)
        }
        return ["x": round(r.minX), "y": round(r.minY), "width": round(r.width), "height": round(r.height)]
    }
}

public enum PointerResolution {
    public static let maxMarkers = 16

    @MainActor
    public static func resolve(_ request: PointRequest, number: Int, environment: ScreenEnvironment, catalog: DeviceCatalog) -> Result<ScreenMarker, Error> {
        var origin = CGPoint.zero
        var divisor: CGFloat = 1
        var window: WindowInfo?
        if let query = request.window {
            guard let found = environment.window(matching: query) else {
                return .failure(CmdError("no on-screen window matches \(query); run `windows` to list them"))
            }
            window = found
            origin = found.bounds.origin
            if request.pixels {
                guard let screen = environment.screen(bestFor: found.bounds) else {
                    return .failure(CmdError("window \(found.id) is not on any display"))
                }
                divisor = screen.scale
            }
        }
        let rect = CGRect(
            x: origin.x + CGFloat(request.x) / divisor,
            y: origin.y + CGFloat(request.y) / divisor,
            width: CGFloat(request.boxWidth ?? 0) / divisor,
            height: CGFloat(request.boxHeight ?? 0) / divisor
        )
        if let window, !window.bounds.contains(CGPoint(x: rect.midX, y: rect.midY)) {
            return .failure(CmdError("target is outside window \(window.id) (\(Int(window.bounds.width))x\(Int(window.bounds.height)) points)\(request.pixels ? "" : "; pass --px for screenshot pixels")"))
        }
        guard environment.screen(containing: CGPoint(x: rect.midX, y: rect.midY)) != nil else {
            return .failure(CmdError("target is not on any display"))
        }
        let rgb = catalog.rgb(forColor: request.color) ?? [255, 255, 0]
        return .success(ScreenMarker(number: number, rect: rect, text: request.text, color: request.color, rgb: rgb, window: window))
    }
}

// MARK: - Geometry

/// Arrow and label placement for one marker, in coordinates local to a screen.
public struct PointerLayout: Equatable {
    /// Side the arrow arrives from, in preference order: diagonals keep the target and the
    /// row it sits in uncovered, steep diagonals fan out from rows of adjacent cells, and
    /// straight-on arrows are the fallback for crowded areas.
    public enum Direction: CaseIterable {
        case fromBottomRight, fromBottomLeft, fromTopRight, fromTopLeft
        case fromSteepBottomRight, fromSteepBottomLeft, fromSteepTopRight, fromSteepTopLeft
        case fromBelow, fromAbove, fromRight, fromLeft

        var vector: CGVector {
            switch self {
            case .fromBottomRight: return CGVector(dx: 1, dy: 1)
            case .fromBottomLeft: return CGVector(dx: -1, dy: 1)
            case .fromTopRight: return CGVector(dx: 1, dy: -1)
            case .fromTopLeft: return CGVector(dx: -1, dy: -1)
            case .fromSteepBottomRight: return CGVector(dx: 0.45, dy: 1)
            case .fromSteepBottomLeft: return CGVector(dx: -0.45, dy: 1)
            case .fromSteepTopRight: return CGVector(dx: 0.45, dy: -1)
            case .fromSteepTopLeft: return CGVector(dx: -0.45, dy: -1)
            case .fromBelow: return CGVector(dx: 0, dy: 1)
            case .fromAbove: return CGVector(dx: 0, dy: -1)
            case .fromRight: return CGVector(dx: 1, dy: 0)
            case .fromLeft: return CGVector(dx: -1, dy: 0)
            }
        }
    }

    public let direction: Direction
    public let tail: CGPoint
    public let tip: CGPoint
    /// Label frame anchored at the arrow tail, kept inside the screen.
    public let label: CGRect

    /// Arrow lengths tried from shortest to longest; longer arrows stagger labels of
    /// markers that sit too close together for the shortest arrows to separate.
    public static let arrowLengths: [CGFloat] = [120, 175, 235, 300, 370]
    public static let ringRadius: CGFloat = 22
    /// Largest pulse scale of a point marker's ring.
    public static let ringPulse: CGFloat = 1.18
    /// Outer radius of a fully pulsed ring including its halo; arrows and labels stay outside it.
    public static let ringExtent: CGFloat = ringRadius * ringPulse + 5
    public static let labelFont = AppFonts.nsFont(size: 16, weight: .bold)
    public static let labelPadding = CGSize(width: 12, height: 8)
    public static let labelMaxWidth: CGFloat = 360

    public static func labelSize(_ text: String?, number: Int?) -> CGSize {
        let content = labelText(text, number: number)
        guard !content.isEmpty else { return .zero }
        let bounds = (content as NSString).boundingRect(
            with: CGSize(width: labelMaxWidth - labelPadding.width * 2, height: 400),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: labelFont]
        )
        return CGSize(width: ceil(bounds.width) + labelPadding.width * 2, height: ceil(bounds.height) + labelPadding.height * 2)
    }

    public static func labelText(_ text: String?, number: Int?) -> String {
        [number.map { "\($0)" }, text].compactMap { $0 }.joined(separator: "  ")
    }

    /// Distance within which other markers count as neighbours when choosing which way to fan out.
    public static let clusterRadius: CGFloat = 300

    /// Lays out several markers on one screen in order. Each marker takes the shortest,
    /// most preferred arrow that keeps its arrow and label on screen without covering
    /// another marker's target, an earlier label, or crossing an earlier arrow; when no
    /// arrow is clean, the best-ranked fallback wins. Markers prefer directions pointing
    /// away from their neighbours, so a row of cells fans outward instead of every arrow
    /// sweeping across the cells after it.
    public static func makeAll(_ items: [(target: CGRect, labelSize: CGSize)], screen: CGRect) -> [PointerLayout] {
        let targets = items.map { item -> CGRect in
            item.target.width == 0 && item.target.height == 0
                ? item.target.insetBy(dx: -ringExtent, dy: -ringExtent)
                : item.target.insetBy(dx: -6, dy: -6)
        }
        let centres = items.map { CGPoint(x: $0.target.midX, y: $0.target.midY) }
        var placed: [PointerLayout] = []
        for (index, item) in items.enumerated() {
            var obstacles = placed.map(\.label).filter { $0.width > 0 }
            obstacles += targets.enumerated().filter { $0.offset != index }.map(\.element)
            let neighbours = centres.enumerated().filter { other in
                other.offset != index && hypot(other.element.x - centres[index].x, other.element.y - centres[index].y) <= clusterRadius
            }.map(\.element)
            placed.append(make(
                target: item.target,
                labelSize: item.labelSize,
                screen: screen,
                avoiding: obstacles,
                arrows: placed.map { ($0.tail, $0.tip) },
                directions: directions(awayFrom: neighbours, at: centres[index])
            ))
        }
        return placed
    }

    /// Direction preference for a marker at `point`: directions on the side facing away from
    /// the neighbours' centroid come first, keeping the default order within each group.
    public static func directions(awayFrom neighbours: [CGPoint], at point: CGPoint) -> [Direction] {
        guard !neighbours.isEmpty else { return Direction.allCases }
        let cx = neighbours.map(\.x).reduce(0, +) / CGFloat(neighbours.count)
        let cy = neighbours.map(\.y).reduce(0, +) / CGFloat(neighbours.count)
        let away = CGVector(dx: point.x - cx, dy: point.y - cy)
        let magnitude = hypot(away.dx, away.dy)
        guard magnitude > 0 else { return Direction.allCases }
        // Ignore an axis that contributes under 30% of the offset (a row has no vertical side).
        let sx = abs(away.dx) >= 0.3 * magnitude ? away.dx : 0
        let sy = abs(away.dy) >= 0.3 * magnitude ? away.dy : 0
        func matches(_ d: Direction) -> Int {
            (d.vector.dx * sx > 0 ? 1 : 0) + (d.vector.dy * sy > 0 ? 1 : 0)
        }
        return Direction.allCases.enumerated()
            .sorted { (matches($0.element), -$0.offset) > (matches($1.element), -$1.offset) }
            .map(\.element)
    }

    /// Picks the first candidate (shortest arrow first, then direction preference) whose
    /// arrow and label stay inside `screen`, clear of `obstacles`, and cross none of `arrows`.
    public static func make(
        target: CGRect,
        labelSize: CGSize,
        screen: CGRect,
        avoiding obstacles: [CGRect] = [],
        arrows: [(CGPoint, CGPoint)] = [],
        directions: [Direction] = Direction.allCases,
        margin: CGFloat = 8
    ) -> PointerLayout {
        let inset = screen.insetBy(dx: margin, dy: margin)
        func area(_ r: CGRect) -> CGFloat { r.isNull ? 0 : r.width * r.height }
        // Fallback ranking: staying on screen first, then crossing no arrows (crossed arrows
        // make "where 2 points" ambiguous), then the fewest shafts through obstacles, then
        // the least label overlap.
        var best: (layout: PointerLayout, score: (CGFloat, Int, Int, CGFloat))?
        for length in arrowLengths {
            for direction in directions {
                let layout = candidate(direction, length: length, target: target, labelSize: labelSize)
                let bounds = layout.label.union(CGRect(origin: layout.tail, size: .zero)).union(CGRect(origin: layout.tip, size: .zero))
                let offscreen = area(bounds) - area(inset.intersection(bounds))
                let crossings = arrows.filter { segmentsCross(layout.tail, layout.tip, $0.0, $0.1) }.count
                let shafts = obstacles.filter { segmentIntersects(layout.tail, layout.tip, $0) }.count
                let overlap = obstacles.reduce(CGFloat(0)) { $0 + area(layout.label.intersection($1)) }
                let score = (offscreen, crossings, shafts, overlap)
                if score == (0, 0, 0, 0) {
                    return layout
                }
                if best == nil || score < best!.score {
                    best = (layout, score)
                }
            }
        }
        let fallback = best!.layout
        guard best!.score.0 > 0 else { return fallback }
        // Nothing fits (tiny screen or huge label): keep the best candidate and clamp the label.
        var label = fallback.label
        label.origin.x = min(max(label.minX, inset.minX), max(inset.minX, inset.maxX - label.width))
        label.origin.y = min(max(label.minY, inset.minY), max(inset.minY, inset.maxY - label.height))
        return PointerLayout(direction: fallback.direction, tail: fallback.tail, tip: fallback.tip, label: label)
    }

    /// Whether the segment from `a` to `b` passes through `rect` (sampled; arrows are short).
    public static func segmentIntersects(_ a: CGPoint, _ b: CGPoint, _ rect: CGRect) -> Bool {
        let steps = 32
        return (0...steps).contains { i in
            let t = CGFloat(i) / CGFloat(steps)
            return rect.contains(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
        }
    }

    /// Whether segments `p1p2` and `q1q2` properly cross each other.
    public static func segmentsCross(_ p1: CGPoint, _ p2: CGPoint, _ q1: CGPoint, _ q2: CGPoint) -> Bool {
        func orient(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> CGFloat {
            (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
        }
        let d1 = orient(q1, q2, p1)
        let d2 = orient(q1, q2, p2)
        let d3 = orient(p1, p2, q1)
        let d4 = orient(p1, p2, q2)
        return ((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) && ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0))
    }

    private static func candidate(_ direction: Direction, length: CGFloat, target: CGRect, labelSize: CGSize) -> PointerLayout {
        let v = direction.vector
        let norm = sqrt(v.dx * v.dx + v.dy * v.dy)
        let unit = CGVector(dx: v.dx / norm, dy: v.dy / norm)
        let tip: CGPoint
        if target.width == 0 && target.height == 0 {
            let offset = ringExtent + 3
            tip = CGPoint(x: target.midX + unit.dx * offset, y: target.midY + unit.dy * offset)
        } else if v.dx != 0 && v.dy != 0 {
            // Arrows arriving from a side point at the box's nearest corner.
            let corner = CGPoint(x: v.dx > 0 ? target.maxX : target.minX, y: v.dy > 0 ? target.maxY : target.minY)
            tip = CGPoint(x: corner.x + unit.dx * 4, y: corner.y + unit.dy * 4)
        } else if v.dy != 0 {
            tip = CGPoint(x: target.midX, y: v.dy > 0 ? target.maxY + 4 : target.minY - 4)
        } else {
            tip = CGPoint(x: v.dx > 0 ? target.maxX + 4 : target.minX - 4, y: target.midY)
        }
        let tail = CGPoint(x: tip.x + unit.dx * length, y: tip.y + unit.dy * length)
        let x: CGFloat
        switch v.dx {
        case let d where d > 0: x = tail.x - (v.dy == 0 ? 0 : 6)
        case let d where d < 0: x = tail.x - labelSize.width + (v.dy == 0 ? 0 : 6)
        default: x = tail.x - labelSize.width / 2
        }
        let y: CGFloat
        switch v.dy {
        case let d where d > 0: y = tail.y
        case let d where d < 0: y = tail.y - labelSize.height
        default: y = tail.y - labelSize.height / 2
        }
        return PointerLayout(direction: direction, tail: tail, tip: tip, label: CGRect(x: x, y: y, width: labelSize.width, height: labelSize.height))
    }
}

// MARK: - Rendering

/// A visible marker positioned on one screen, in coordinates local to that screen.
public struct PlacedMarker {
    public let marker: ScreenMarker
    public let rect: CGRect
    public let layout: PointerLayout

    /// Distance from the arrow shaft that still counts as a click on the arrow.
    public static let arrowHitSlop: CGFloat = 10

    /// Whether a click at `point` lands on any part of the marker: its ring or box, arrow, or label.
    public func contains(_ point: CGPoint) -> Bool {
        let target = marker.isPoint
            ? CGRect(x: rect.midX, y: rect.midY, width: 0, height: 0).insetBy(dx: -PointerLayout.ringExtent, dy: -PointerLayout.ringExtent)
            : rect.insetBy(dx: -5, dy: -5)
        if layout.label.contains(point) || target.contains(point) {
            return true
        }
        return PlacedMarker.distance(from: point, toSegment: layout.tail, layout.tip) <= PlacedMarker.arrowHitSlop
    }

    public static func distance(from p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }
}

public enum ScreenPointerPlacement {
    /// Positions the visible (not clicked-away) markers whose target centre lies on `screenFrame`.
    public static func place(_ markers: [ScreenMarker], screenFrame: CGRect) -> [PlacedMarker] {
        let onScreen = markers.filter { !$0.hidden && screenFrame.contains(CGPoint(x: $0.rect.midX, y: $0.rect.midY)) }
        let rects = onScreen.map { $0.rect.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY) }
        let showNumbers = markers.count > 1
        let layouts = PointerLayout.makeAll(
            onScreen.indices.map { (rects[$0], PointerLayout.labelSize(onScreen[$0].text, number: showNumbers ? onScreen[$0].number : nil)) },
            screen: CGRect(origin: .zero, size: screenFrame.size)
        )
        return onScreen.indices.map { PlacedMarker(marker: onScreen[$0], rect: rects[$0], layout: layouts[$0]) }
    }

    /// The marker under a screen-local point, topmost (last drawn) first.
    public static func marker(at point: CGPoint, in placed: [PlacedMarker]) -> Int? {
        placed.last { $0.contains(point) }?.marker.number
    }
}

public struct ScreenPointerView: View {
    public let markers: [ScreenMarker]
    /// The displayed screen's frame in global display points.
    public let screenFrame: CGRect

    @State private var pulse = false

    public var body: some View {
        let placed = ScreenPointerPlacement.place(markers, screenFrame: screenFrame)
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(placed, id: \.marker.number) { item in
                let marker = item.marker
                let layout = item.layout
                let color = Color(
                    red: Double(marker.rgb[0]) / 255,
                    green: Double(marker.rgb[1]) / 255,
                    blue: Double(marker.rgb[2]) / 255
                )
                let style = ArrowShape.Style(target: item.rect)
                targetShape(marker: marker, rect: item.rect, color: color)
                ArrowShape(tail: layout.tail, tip: layout.tip, head: style.head)
                    .stroke(Color.black.opacity(0.75), style: StrokeStyle(lineWidth: style.lineWidth + 5, lineCap: .round, lineJoin: .round))
                ArrowShape(tail: layout.tail, tip: layout.tip, head: style.head)
                    .stroke(color, style: StrokeStyle(lineWidth: style.lineWidth, lineCap: .round, lineJoin: .round))
                if layout.label.width > 0 {
                    labelView(marker: marker, color: color)
                        .frame(width: layout.label.width, height: layout.label.height)
                        .position(x: layout.label.midX, y: layout.label.midY)
                }
            }
        }
        .frame(width: screenFrame.width, height: screenFrame.height, alignment: .topLeading)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }

    @ViewBuilder
    private func targetShape(marker: ScreenMarker, rect: CGRect, color: Color) -> some View {
        if marker.isPoint {
            let r = PointerLayout.ringRadius
            // Halo and ring pulse as one shape.
            ZStack {
                Circle().stroke(Color.black.opacity(0.75), lineWidth: 9)
                Circle().stroke(color, lineWidth: 5)
            }
            .frame(width: r * 2, height: r * 2)
            .scaleEffect(pulse ? PointerLayout.ringPulse : 0.92)
            .position(x: rect.midX, y: rect.midY)
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
                .position(x: rect.midX, y: rect.midY)
        } else {
            RoundedRectangle(cornerRadius: 6)
                .fill(color.opacity(pulse ? 0.22 : 0.08))
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
            // Outline hugs the target (2pt outset) so neighbouring cells stay distinguishable.
            RoundedRectangle(cornerRadius: 5)
                .stroke(Color.black.opacity(0.75), lineWidth: 6)
                .frame(width: rect.width + 2, height: rect.height + 2)
                .position(x: rect.midX, y: rect.midY)
            RoundedRectangle(cornerRadius: 5)
                .stroke(color, lineWidth: 3)
                .frame(width: rect.width + 2, height: rect.height + 2)
                .position(x: rect.midX, y: rect.midY)
        }
    }

    private func labelView(marker: ScreenMarker, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(PointerLayout.labelText(marker.text, number: markers.count > 1 ? marker.number : nil))
                .font(Font(PointerLayout.labelFont))
                .foregroundColor(.black)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, PointerLayout.labelPadding.width)
        .padding(.vertical, PointerLayout.labelPadding.height)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(color))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.black.opacity(0.75), lineWidth: 2))
    }
}

public struct ArrowShape: Shape {
    /// Arrow proportions for a target. Small boxes (grid cells, keys) get a thinner shaft and
    /// a head no wider than the box, so the head never spills over neighbouring cells.
    public struct Style: Equatable {
        let head: CGFloat
        let lineWidth: CGFloat

        init(target: CGRect) {
            let side = min(target.width, target.height)
            guard side > 0, side < 26 else {
                head = 22
                lineWidth = 6
                return
            }
            head = max(10, side * 0.85)
            lineWidth = 4
        }
    }

    public let tail: CGPoint
    public let tip: CGPoint
    public var head: CGFloat = 22

    public func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: tail)
        path.addLine(to: tip)
        let angle = atan2(tip.y - tail.y, tip.x - tail.x)
        let spread: CGFloat = .pi / 7
        path.move(to: CGPoint(x: tip.x - head * cos(angle - spread), y: tip.y - head * sin(angle - spread)))
        path.addLine(to: tip)
        path.addLine(to: CGPoint(x: tip.x - head * cos(angle + spread), y: tip.y - head * sin(angle + spread)))
        return path
    }
}

// MARK: - Windows

/// Borderless overlay panel on one display. It never becomes key and never activates the
/// app, so clicking a marker does not take focus away from the app the user is working in.
public final class ScreenPointerWindow: NSPanel {
    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }
}

/// Hosts the marker drawing and turns a click on any part of a marker into a hide. It takes
/// the first click on the inactive overlay, so one click is enough.
public final class ScreenPointerHostingView: NSHostingView<ScreenPointerView> {
    public var placed: [PlacedMarker] = []
    public var onHide: (Int) -> Void = { _ in }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    public override func mouseDown(with event: NSEvent) {
        var local = convert(event.locationInWindow, from: nil)
        if !isFlipped {
            local.y = bounds.height - local.y
        }
        if let number = ScreenPointerPlacement.marker(at: local, in: placed) {
            onHide(number)
        }
    }
}

/// What the screen-pointer windows draw from: the markers, the displays they sit on, and
/// where a click on a marker is reported.
@MainActor
public protocol ScreenMarkerSource: AnyObject {
    var screenMarkers: [ScreenMarker] { get }
    var screenMarkersPublisher: AnyPublisher<[ScreenMarker], Never> { get }
    var screenEnvironment: ScreenEnvironment { get }
    func hideScreenMarker(number: Int)
}

/// Keeps one overlay panel per display that shows a marker. Panels ignore the mouse except
/// while the cursor is over a marker (its ring or box, arrow, or label), so clicks anywhere
/// else reach the app underneath.
@MainActor
public final class ScreenPointerController {
    private let model: ScreenMarkerSource
    private var windows: [String: ScreenPointerWindow] = [:]
    /// Visible markers per panel, in panel-local top-left coordinates.
    private var placed: [String: [PlacedMarker]] = [:]
    private var subscription: AnyCancellable?
    private var screenObserver: NSObjectProtocol?
    private var mouseMonitors: [Any] = []

    public init(model: ScreenMarkerSource) {
        self.model = model
        // The source is main-actor isolated, so changes already arrive on the main thread.
        subscription = model.screenMarkersPublisher
            .sink { [weak self] markers in self?.render(markers) }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.closeAll()
                self.render(self.model.screenMarkers)
            }
        }
    }

    /// Frames (global display points) of the overlay windows currently on screen.
    public var visibleFrames: [CGRect] {
        windows.values.filter(\.isVisible).map { window in
            let primaryHeight = model.screenEnvironment.screens().first?.frame.height ?? 0
            return CGRect(x: window.frame.minX, y: primaryHeight - window.frame.maxY, width: window.frame.width, height: window.frame.height)
        }
    }

    /// Whether the panel under a global display point currently accepts clicks.
    public func acceptsClick(atGlobal point: CGPoint) -> Bool {
        let primaryHeight = model.screenEnvironment.screens().first?.frame.height ?? 0
        let cocoa = NSPoint(x: point.x, y: primaryHeight - point.y)
        return windows.values.contains { $0.frame.contains(cocoa) && !$0.ignoresMouseEvents }
    }

    /// Makes the panel under the cursor clickable only while the cursor is over a marker.
    /// `location` is in Cocoa screen coordinates, as `NSEvent.mouseLocation` reports.
    public func updateMouse(at location: NSPoint) {
        for (key, window) in windows {
            let local = CGPoint(x: location.x - window.frame.minX, y: window.frame.maxY - location.y)
            let overMarker = window.frame.contains(location) && ScreenPointerPlacement.marker(at: local, in: placed[key] ?? []) != nil
            if window.ignoresMouseEvents == overMarker {
                window.ignoresMouseEvents = !overMarker
            }
        }
    }

    /// Simulates a click at a global display point: hides the marker there, as a real click
    /// on the panel would. Returns the hidden marker number.
    @discardableResult
    public func click(atGlobal point: CGPoint) -> Int? {
        let primaryHeight = model.screenEnvironment.screens().first?.frame.height ?? 0
        let cocoa = NSPoint(x: point.x, y: primaryHeight - point.y)
        updateMouse(at: cocoa)
        guard let window = windows.values.first(where: { $0.frame.contains(cocoa) && !$0.ignoresMouseEvents }),
              let view = window.contentView as? ScreenPointerHostingView,
              let event = NSEvent.mouseEvent(
                  with: .leftMouseDown,
                  location: window.convertPoint(fromScreen: cocoa),
                  modifierFlags: [],
                  timestamp: 0,
                  windowNumber: window.windowNumber,
                  context: nil,
                  eventNumber: 0,
                  clickCount: 1,
                  pressure: 1
              ) else { return nil }
        let before = Set(model.screenMarkers.filter(\.hidden).map(\.number))
        view.mouseDown(with: event)
        return model.screenMarkers.first { $0.hidden && !before.contains($0.number) }?.number
    }

    private func render(_ markers: [ScreenMarker]) {
        let screens = model.screenEnvironment.screens()
        let primaryHeight = screens.first?.frame.height ?? 0
        var used: Set<String> = []
        for screen in screens {
            let onScreen = ScreenPointerPlacement.place(markers, screenFrame: screen.frame)
            guard !onScreen.isEmpty else { continue }
            let key = Self.key(screen.frame)
            used.insert(key)
            let window = windows[key] ?? makeWindow(for: screen.frame, primaryHeight: primaryHeight)
            windows[key] = window
            placed[key] = onScreen
            let view = ScreenPointerHostingView(rootView: ScreenPointerView(markers: markers, screenFrame: screen.frame))
            view.placed = onScreen
            view.onHide = { [weak model] (number: Int) in model?.hideScreenMarker(number: number) }
            window.contentView = view
            window.orderFrontRegardless()
        }
        for (key, window) in windows where !used.contains(key) {
            window.orderOut(nil)
            windows[key] = nil
            placed[key] = nil
        }
        updateMouseMonitors()
        updateMouse(at: NSEvent.mouseLocation)
    }

    /// Watches the cursor only while some marker is on screen; no markers, no monitoring.
    private func updateMouseMonitors() {
        let needed = placed.values.contains { !$0.isEmpty }
        if needed && mouseMonitors.isEmpty {
            let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
            if let global = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] _ in
                MainActor.assumeIsolated { self?.updateMouse(at: NSEvent.mouseLocation) }
            }) {
                mouseMonitors.append(global)
            }
            if let local = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] event in
                MainActor.assumeIsolated { self?.updateMouse(at: NSEvent.mouseLocation) }
                return event
            }) {
                mouseMonitors.append(local)
            }
        } else if !needed && !mouseMonitors.isEmpty {
            mouseMonitors.forEach(NSEvent.removeMonitor)
            mouseMonitors.removeAll()
        }
    }

    public var isMonitoringMouse: Bool { !mouseMonitors.isEmpty }

    private static func key(_ frame: CGRect) -> String {
        "\(frame.minX),\(frame.minY),\(frame.width),\(frame.height)"
    }

    private func makeWindow(for frame: CGRect, primaryHeight: CGFloat) -> ScreenPointerWindow {
        let cocoaFrame = NSRect(x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height)
        let window = ScreenPointerWindow(contentRect: cocoaFrame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isFloatingPanel = true
        window.hidesOnDeactivate = false
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.overlayWindow)))
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.isReleasedWhenClosed = false
        window.setFrame(cocoaFrame, display: false)
        return window
    }

    private func closeAll() {
        for window in windows.values {
            window.orderOut(nil)
        }
        windows.removeAll()
        placed.removeAll()
    }
}
