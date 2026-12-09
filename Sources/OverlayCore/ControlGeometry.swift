import SwiftUI

/// A controller's top panel: drawing canvas and the outline of every addressable control,
/// in canvas units (the HUD scales them to fit).
public protocol FaceplateGeometry {
    var canvasSize: CGSize { get }
    var controls: [ControlGeometry] { get }
    func control(for id: String) -> ControlGeometry?
}

extension FaceplateGeometry {
    public var aspectRatio: CGFloat { canvasSize.width / canvasSize.height }
}

public enum ChamferCorner: Equatable, Sendable {
    case topLeft, topRight, bottomLeft, bottomRight
}

public enum CursorDirection: Equatable, Sendable {
    case left, right, up, down
}

public enum ControlShape: Equatable, Sendable {
    case roundedRect(cornerRadius: CGFloat)
    case chamferedPad(ChamferCorner)
    case cursor(CursorDirection)
    case circle
    case rect
}

public enum PointerSide: Equatable, Sendable {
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

    public init(id: String, rect: CGRect, shape: ControlShape, displayName: String, pointerSide: PointerSide) {
        self.id = id
        self.rect = rect
        self.shape = shape
        self.displayName = displayName
        self.pointerSide = pointerSide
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
