import CoreGraphics
import Foundation
import OverlayCore

/// Launchpad Pro [MK3] top panel in millimetres (268 × 268 body, origin top-left), measured
/// from the User Guide's top-view photo (p11): pads 20.8 mm on a 24.0 mm pitch, buttons about
/// 20.5 × 20.3 mm, the two bottom rows 9.7 mm tall, Shift and Setup about 10 mm square.
/// Measurements are approximate (about ±0.5 mm).
public struct LaunchpadFaceplate: FaceplateGeometry {
    public static let shared = LaunchpadFaceplate()

    public let canvasSize = CGSize(width: 268, height: 268)
    public let controls: [ControlGeometry]
    private let byID: [String: ControlGeometry]

    static let padOrigin = CGPoint(x: 39.3, y: 38.1)
    static let padPitch: CGFloat = 24.0
    static let padSize: CGFloat = 20.8
    static let buttonSize = CGSize(width: 20.5, height: 20.3)

    public init() {
        controls = Self.buildControls()
        byID = Dictionary(uniqueKeysWithValues: controls.map { ($0.id, $0) })
    }

    public func control(for id: String) -> ControlGeometry? {
        byID[LaunchpadControls.normalize(id) ?? id]
    }

    static func columnCenterX(_ column: Int) -> CGFloat {
        padOrigin.x + padPitch * CGFloat(column - 1) + padSize / 2
    }

    static func rowCenterY(_ row: Int) -> CGFloat {
        padOrigin.y + padPitch * CGFloat(row - 1) + padSize / 2
    }

    static func buildControls() -> [ControlGeometry] {
        var result: [ControlGeometry] = []
        let w = buttonSize.width
        let h = buttonSize.height

        // Top row: ◄ ► Session Note Chord Custom Sequencer Projects over pad columns 1–8.
        let topIDs = ["left", "right", "session", "note", "chord", "custom", "sequencer", "projects"]
        for (i, id) in topIDs.enumerated() {
            result.append(ControlGeometry(
                id: id,
                rect: CGRect(x: columnCenterX(i + 1) - w / 2, y: 13.8, width: w, height: h),
                shape: .roundedRect(cornerRadius: 1.6),
                displayName: LaunchpadControls.displayName(for: id) ?? id.uppercased(),
                pointerSide: .above
            ))
        }
        result.append(ControlGeometry(id: "shift", rect: CGRect(x: 20.3, y: 18.9, width: 10.2, height: 10.0), shape: .roundedRect(cornerRadius: 1.4), displayName: "SHIFT", pointerSide: .above))
        result.append(ControlGeometry(id: "logo", rect: CGRect(x: 231.7, y: 13.1, width: 21.6, height: 21.6), shape: .roundedRect(cornerRadius: 1.6), displayName: "LOGO", pointerSide: .above))

        // Left column: ▲ ▼ Clear Duplicate Quantise Fixed Length Play Record beside pad rows 1–8.
        for (i, entry) in LaunchpadControls.leftColumn.enumerated() {
            result.append(ControlGeometry(
                id: entry.id,
                rect: CGRect(x: 14.9, y: rowCenterY(i + 1) - h / 2, width: w, height: h),
                shape: .roundedRect(cornerRadius: 1.6),
                displayName: entry.name,
                pointerSide: .right
            ))
        }

        // Pads, with the four centre pads chamfered toward the middle.
        for row in 1...8 {
            for col in 1...8 {
                let shape: ControlShape
                switch (row, col) {
                case (4, 4): shape = .chamferedPad(.bottomRight)
                case (4, 5): shape = .chamferedPad(.bottomLeft)
                case (5, 4): shape = .chamferedPad(.topRight)
                case (5, 5): shape = .chamferedPad(.topLeft)
                default: shape = .roundedRect(cornerRadius: 1.6)
                }
                result.append(ControlGeometry(
                    id: "pad:\(row),\(col)",
                    rect: CGRect(x: padOrigin.x + padPitch * CGFloat(col - 1), y: padOrigin.y + padPitch * CGFloat(row - 1), width: padSize, height: padSize),
                    shape: shape,
                    displayName: "PAD \(row),\(col)",
                    pointerSide: .right
                ))
            }
        }

        // Right column: eight Scene Launch buttons beside pad rows 1–8.
        for n in 1...8 {
            result.append(ControlGeometry(
                id: "scene:\(n)",
                rect: CGRect(x: 232.4, y: rowCenterY(n) - h / 2, width: w, height: h),
                shape: .roundedRect(cornerRadius: 1.6),
                displayName: "SCENE \(n)",
                pointerSide: .left
            ))
        }

        // Track Select and Track Control rows under pad columns 1–8.
        for n in 1...8 {
            result.append(ControlGeometry(
                id: "track:\(n)",
                rect: CGRect(x: columnCenterX(n) - w / 2, y: 231.2, width: w, height: 9.7),
                shape: .roundedRect(cornerRadius: 1.2),
                displayName: "TRACK \(n)",
                pointerSide: .above
            ))
            result.append(ControlGeometry(
                id: "track-control:\(n)",
                rect: CGRect(x: columnCenterX(n) - w / 2, y: 244.5, width: w, height: 9.7),
                shape: .roundedRect(cornerRadius: 1.2),
                displayName: LaunchpadControls.trackControlNames[n - 1],
                pointerSide: .above
            ))
        }

        result.append(ControlGeometry(id: "setup", rect: CGRect(x: 19.9, y: 237.5, width: 10.5, height: 10.5), shape: .roundedRect(cornerRadius: 1.4), displayName: "SETUP", pointerSide: .above))
        return result
    }
}
