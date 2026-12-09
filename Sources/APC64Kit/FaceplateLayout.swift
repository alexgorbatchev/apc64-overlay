import AppKit
import OverlayCore
import SwiftUI

public enum FaceplateAssets {
    public static let faceplateImage: NSImage? = {
        guard let url = Bundle.module.url(forResource: "apc64-faceplate", withExtension: "png") else {
            return nil
        }
        return NSImage(contentsOf: url)
    }()
}

public enum ChamferCorner: Equatable {
    case topLeft, topRight, bottomLeft, bottomRight
}

public enum CursorDirection: Equatable {
    case left, right, up, down
}

public enum ControlShape: Equatable {
    case roundedRect(cornerRadius: CGFloat)
    case chamferedPad(ChamferCorner)
    case cursor(CursorDirection)
    case circle
    case rect
}

public enum PointerSide: Equatable {
    case above, below, left, right

    public var symbol: String {
        switch self {
        case .above: return "↓"
        case .below: return "↑"
        case .left: return "→"
        case .right: return "←"
        }
    }
}

public struct ControlGeometry: Identifiable, Equatable {
    public let id: String
    public let rect: CGRect
    public let shape: ControlShape
    public let displayName: String
    public let pointerSide: PointerSide
}

/// Exact Akai APC64 top-panel coordinates derived from the official User Guide vector diagram.
public enum FaceplateLayout {
    /// Tight-cropped viewBox (1.0pt margin around chassis outline).
    private static let cropShift: CGFloat = 3.0
    public static let canvasSize = CGSize(width: 505.039, height: 369.559)
    public static let aspectRatio: CGFloat = canvasSize.width / canvasSize.height

    public static let padOrigin = CGPoint(x: 127.317 - cropShift, y: 47.683 - cropShift)
    public static let padSize = CGSize(width: 28.48, height: 28.46)
    public static let padStepX: CGFloat = 32.537
    public static let padStepY: CGFloat = 32.537

    public static func padRect(_ row: Int, _ column: Int) -> CGRect {
        CGRect(
            x: padOrigin.x + padStepX * CGFloat(column),
            y: padOrigin.y + padStepY * CGFloat(row),
            width: padSize.width,
            height: padSize.height
        )
    }

    public static func pad(_ row: Int, _ column: Int) -> CGPoint {
        let rect = padRect(row, column)
        return CGPoint(x: rect.midX, y: rect.midY)
    }

    public static let controls: [ControlGeometry] = buildControls()

    public static let controlsByID: [String: ControlGeometry] = Dictionary(
        uniqueKeysWithValues: controls.map { ($0.id, $0) }
    )

    public static func control(for id: String) -> ControlGeometry? {
        controlsByID[id]
    }

    /// Exact 9 LED indicator dot centers beside each Touch Strip (1...8), ordered bottom (0) to top (8).
    public static func stripLEDDots(for stripIndex: Int) -> [CGPoint] {
        let x: CGFloat
        let bottomY: CGFloat
        let stepY: CGFloat
        switch stripIndex {
        case 1: x = 39.74; bottomY = 149.45; stepY = 11.098
        case 2: x = 81.79; bottomY = 149.46; stepY = 11.100
        case 3: x = 39.74; bottomY = 284.45; stepY = 11.104
        case 4: x = 81.79; bottomY = 284.45; stepY = 11.104
        case 5: x = 423.04; bottomY = 149.47; stepY = 11.105
        case 6: x = 465.05; bottomY = 149.47; stepY = 11.105
        case 7: x = 423.04; bottomY = 284.48; stepY = 11.110
        case 8: x = 465.05; bottomY = 284.48; stepY = 11.108
        default: return []
        }
        return (0..<9).map { idx in
            CGPoint(x: x, y: bottomY - stepY * CGFloat(idx))
        }
    }

    public static let stripLEDDotDiameter: CGFloat = 2.65

    private static func shifted(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
        CGRect(x: x - cropShift, y: y - cropShift, width: w, height: h)
    }

    private static func buildControls() -> [ControlGeometry] {
        var result: [ControlGeometry] = []

        // 1. Touch strips (hardware 1-4 on left, 5-8 on right)
        let strips: [(String, CGRect, String, PointerSide)] = [
            ("strip:left:1", shifted(13.77, 52.66, 26.07, 111.15), "STRIP 1", .right),
            ("strip:left:2", shifted(55.83, 52.66, 26.07, 111.15), "STRIP 2", .right),
            ("strip:left:3", shifted(14.30, 187.72, 25.53, 111.15), "STRIP 3", .right),
            ("strip:left:4", shifted(55.83, 187.72, 25.53, 111.15), "STRIP 4", .right),
            ("strip:right:1", shifted(429.02, 52.66, 26.07, 111.15), "STRIP 5", .left),
            ("strip:right:2", shifted(471.09, 52.66, 26.07, 111.15), "STRIP 6", .left),
            ("strip:right:3", shifted(429.56, 187.72, 25.53, 111.15), "STRIP 7", .left),
            ("strip:right:4", shifted(471.09, 187.72, 25.53, 111.15), "STRIP 8", .left),
        ]
        for (id, rect, name, side) in strips {
            result.append(ControlGeometry(id: id, rect: rect, shape: .roundedRect(cornerRadius: 2.5), displayName: name, pointerSide: side))
        }

        // 2. Mode & Transport row (pointer above so silkscreen Shift sub-labels stay unobstructed)
        let topRow: [(String, CGFloat, String)] = [
            ("session", 127.14, "SESSION"),
            ("note", 154.16, "NOTE"),
            ("chord", 181.13, "CHORD"),
            ("step-seq", 208.09, "STEP SEQ"),
            ("project", 235.05, "PROJECT"),
            ("custom", 262.08, "CUSTOM"),
            ("play", 306.48, "PLAY"),
            ("stop", 333.51, "STOP"),
            ("record", 360.47, "RECORD"),
        ]
        for (id, x, name) in topRow {
            result.append(ControlGeometry(
                id: id,
                rect: shifted(x, 20.48, 23.28, 17.86),
                shape: .roundedRect(cornerRadius: 2.2),
                displayName: name,
                pointerSide: .above
            ))
        }

        // 3. Left control column (17 buttons)
        let leftCol: [(String, CGFloat, String)] = [
            ("device", 47.50, "DEVICE"),
            ("volume", 63.56, "VOLUME"),
            ("pan", 79.74, "PAN"),
            ("send", 95.86, "SEND"),
            ("channel-strip", 112.04, "CH STRIP"),
            ("off", 128.16, "OFF"),
            ("tempo", 152.61, "TEMPO"),
            ("clear", 177.05, "CLEAR"),
            ("duplicate", 194.49, "DUPLICATE"),
            ("fixed-length", 214.98, "FIXED LEN"),
            ("quantize", 231.52, "QUANTIZE"),
            ("undo", 253.93, "UNDO"),
            ("shift", 274.43, "SHIFT"),
            ("track-record", 295.88, "REC ARM"),
            ("track-mute", 312.00, "MUTE"),
            ("track-solo", 328.18, "SOLO"),
            ("track-stop", 344.23, "CLIP STOP"),
        ]
        for (id, y, name) in leftCol {
            result.append(ControlGeometry(
                id: id,
                rect: shifted(94.72, y, 23.31, 12.46),
                shape: .roundedRect(cornerRadius: 2.0),
                displayName: name,
                pointerSide: .right
            ))
        }

        // 4. 8x8 Pad Grid (with real octagonal center chamfer on pads 4,4; 4,5; 5,4; 5,5)
        for row in 0..<8 {
            for col in 0..<8 {
                let shape: ControlShape
                switch (row, col) {
                case (3, 3): shape = .chamferedPad(.bottomRight)
                case (3, 4): shape = .chamferedPad(.bottomLeft)
                case (4, 3): shape = .chamferedPad(.topRight)
                case (4, 4): shape = .chamferedPad(.topLeft)
                default: shape = .roundedRect(cornerRadius: 2.2)
                }
                result.append(ControlGeometry(
                    id: "pad:\(row + 1),\(col + 1)",
                    rect: padRect(row, col),
                    shape: shape,
                    displayName: "PAD \(row + 1),\(col + 1)",
                    pointerSide: .right
                ))
            }
        }

        // 5. Right Scene Launch column (8 buttons)
        let sceneYs: [CGFloat] = [52.96, 85.55, 118.03, 150.57, 183.11, 215.64, 248.18, 280.72]
        for (idx, y) in sceneYs.enumerated() {
            result.append(ControlGeometry(
                id: "scene:\(idx + 1)",
                rect: shifted(392.89, y, 23.31, 17.86),
                shape: .roundedRect(cornerRadius: 2.2),
                displayName: "SCENE \(idx + 1)",
                pointerSide: .left
            ))
        }

        // 6. Track Select & Track Control rows
        let trackXs: [CGFloat] = [127.14, 159.68, 192.27, 224.75, 257.29, 289.88, 322.42, 354.90]
        for (idx, x) in trackXs.enumerated() {
            result.append(ControlGeometry(
                id: "track:\(idx + 1)",
                rect: shifted(x, 315.65, 28.86, 13.30),
                shape: .roundedRect(cornerRadius: 2.0),
                displayName: "TRACK \(idx + 1)",
                pointerSide: .above
            ))
            result.append(ControlGeometry(
                id: "track-control:\(idx + 1)",
                rect: shifted(x, 336.62, 28.86, 20.13),
                shape: .roundedRect(cornerRadius: 2.2),
                displayName: "CTRL \(idx + 1)",
                pointerSide: .above
            ))
        }

        // 7. Bottom-left Cursor cluster (authentic pentagons & trapezoids)
        result.append(ControlGeometry(
            id: "left",
            rect: shifted(15.02, 315.59, 22.18, 41.17),
            shape: .cursor(.left),
            displayName: "LEFT",
            pointerSide: .above
        ))
        result.append(ControlGeometry(
            id: "right",
            rect: shifted(58.47, 315.59, 22.11, 41.17),
            shape: .cursor(.right),
            displayName: "RIGHT",
            pointerSide: .above
        ))
        result.append(ControlGeometry(
            id: "up",
            rect: shifted(34.50, 315.59, 26.72, 19.65),
            shape: .cursor(.up),
            displayName: "UP",
            pointerSide: .above
        ))
        result.append(ControlGeometry(
            id: "down",
            rect: shifted(34.50, 337.10, 26.72, 19.66),
            shape: .cursor(.down),
            displayName: "DOWN",
            pointerSide: .above
        ))

        // 8. Bottom-right OLED display & Encoder
        result.append(ControlGeometry(
            id: "oled",
            rect: shifted(406.43, 328.36, 31.46, 16.11),
            shape: .rect,
            displayName: "OLED",
            pointerSide: .above
        ))
        result.append(ControlGeometry(
            id: "encoder",
            rect: shifted(460.54, 324.40, 23.61, 23.61),
            shape: .circle,
            displayName: "ENCODER",
            pointerSide: .above
        ))

        return result
    }
}

public struct ControlOutlineShape: Shape {
    public let kind: ControlShape
    public let scale: CGFloat

    public init(kind: ControlShape, scale: CGFloat) {
        self.kind = kind
        self.scale = scale
    }

    public func path(in rect: CGRect) -> Path {
        switch kind {
        case .rect:
            return Path(rect)
        case .circle:
            return Path(ellipseIn: rect)
        case .roundedRect(let radius):
            return Path(roundedRect: rect, cornerRadius: radius * scale)
        case .chamferedPad(let corner):
            return chamferedPath(in: rect, corner: corner)
        case .cursor(let direction):
            return cursorPath(in: rect, direction: direction)
        }
    }

    private func chamferedPath(in rect: CGRect, corner: ChamferCorner) -> Path {
        let r = 2.2 * scale
        let cut = rect.width * 0.202
        var path = Path()
        switch corner {
        case .bottomRight:
            path.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
            path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + r), control: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - cut))
            path.addLine(to: CGPoint(x: rect.maxX - cut, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
            path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - r), control: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
            path.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        case .bottomLeft:
            path.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
            path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + r), control: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
            path.addQuadCurve(to: CGPoint(x: rect.maxX - r, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX + cut, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - cut))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
            path.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        case .topRight:
            path.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX - cut, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + cut))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
            path.addQuadCurve(to: CGPoint(x: rect.maxX - r, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
            path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - r), control: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
            path.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        case .topLeft:
            path.move(to: CGPoint(x: rect.minX + cut, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
            path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + r), control: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
            path.addQuadCurve(to: CGPoint(x: rect.maxX - r, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
            path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - r), control: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + cut))
            path.closeSubpath()
        }
        return path
    }

    private func cursorPath(in rect: CGRect, direction: CursorDirection) -> Path {
        var path = Path()
        let cornerR = 1.8 * scale
        switch direction {
        case .left:
            let insetX = rect.width * (4.56 / 22.18)
            path.move(to: CGPoint(x: rect.minX + cornerR, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX - insetX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX - insetX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX + cornerR, y: rect.maxY))
            path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - cornerR), control: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + cornerR))
            path.addQuadCurve(to: CGPoint(x: rect.minX + cornerR, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        case .right:
            let insetX = rect.width * (4.55 / 22.11)
            path.move(to: CGPoint(x: rect.minX + insetX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX - cornerR, y: rect.minY))
            path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + cornerR), control: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - cornerR))
            path.addQuadCurve(to: CGPoint(x: rect.maxX - cornerR, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX + insetX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
            path.closeSubpath()
        case .up:
            let insetX = rect.width * (4.38 / 26.72)
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX - insetX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX + insetX, y: rect.maxY))
            path.closeSubpath()
        case .down:
            let insetX = rect.width * (4.38 / 26.72)
            path.move(to: CGPoint(x: rect.minX + insetX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX - insetX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
        }
        return path
    }
}
