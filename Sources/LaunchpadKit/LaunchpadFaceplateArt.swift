import OverlayCore
import SwiftUI

/// Drawn top panel of the Launchpad Pro [MK3] in the same line-art style as the APC64 artwork:
/// a dark body, double-line control outlines, and the printed legends (primary top-left, the
/// Shift function in muted text below it). Laid out from `LaunchpadFaceplate` so highlights line
/// up exactly. Legends follow the User Guide's top-view photo (p11).
public struct LaunchpadFaceplateArt: View {
    /// Points per millimetre.
    public let scale: CGFloat

    public init(scale: CGFloat) {
        self.scale = scale
    }

    static let body = Color(red: 0x18 / 255, green: 0x1B / 255, blue: 0x22 / 255)
    static let line = Color(red: 0xAD / 255, green: 0xB2 / 255, blue: 0xBA / 255)
    static let ink = Color(red: 0xE4 / 255, green: 0xE8 / 255, blue: 0xEE / 255)
    static let secondaryInk = Color(red: 0x8C / 255, green: 0x97 / 255, blue: 0xAB / 255)

    /// Symbol printed centred on a control instead of a text legend.
    static func symbol(for id: String) -> String? {
        switch id {
        case "left": return "◀"
        case "right": return "▶"
        case "up": return "▲"
        case "down": return "▼"
        case "play": return "▷"
        case "record": return "○"
        default: return id.hasPrefix("scene:") ? "›" : nil
        }
    }

    /// Primary legend printed in the control's top-left corner.
    static func legend(for id: String) -> String? {
        switch id {
        case "logo", "up", "down", "left", "right", "play", "record": return nil
        case "shift": return "SHIFT"
        case "setup": return "SETUP"
        default:
            if id.hasPrefix("pad:") || id.hasPrefix("track:") || id.hasPrefix("scene:") { return nil }
            return LaunchpadControls.displayName(for: id)
        }
    }

    /// Shift function printed under the primary legend.
    static func secondaryLegend(for id: String) -> String? {
        let fixed = [
            "projects": "SAVE",
            "duplicate": "DOUBLE",
            "quantise": "RECORD QUANTISE",
            "record": "CAPTURE MIDI",
        ]
        if let text = fixed[id] { return text }
        let sceneFunctions = ["PATTERNS", "STEPS", "PATTERNS SETTINGS", "VELOCITY", "PROBABILITY", "MUTATION", "MICRO-STEP", "PRINT TO CLIP"]
        let trackFunctions = ["UNDO", "REDO", "CLICK", nil, nil, "TAP", "TEMPO", "SWING"]
        if let n = Self.number(id, prefix: "scene:") { return sceneFunctions[n - 1] }
        if let n = Self.number(id, prefix: "track-control:") { return trackFunctions[n - 1] }
        return nil
    }

    private static func number(_ id: String, prefix: String) -> Int? {
        guard id.hasPrefix(prefix), let n = Int(id.dropFirst(prefix.count)), (1...8).contains(n) else { return nil }
        return n
    }

    public var body: some View {
        let faceplate = LaunchpadFaceplate.shared
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6 * scale)
                .fill(Self.body)
                .overlay(DoubleOutline(shape: RoundedRectangle(cornerRadius: 6 * scale), scale: scale))
                .frame(width: faceplate.canvasSize.width * scale, height: faceplate.canvasSize.height * scale)

            ForEach(faceplate.controls) { control in
                controlArt(control)
            }
        }
        .frame(width: faceplate.canvasSize.width * scale, height: faceplate.canvasSize.height * scale, alignment: .topLeading)
    }

    @ViewBuilder
    private func controlArt(_ control: ControlGeometry) -> some View {
        let rect = CGRect(x: control.rect.minX * scale, y: control.rect.minY * scale, width: control.rect.width * scale, height: control.rect.height * scale)
        let shape = ControlOutlineShape(kind: control.shape, scale: scale)
        let isShort = control.rect.height < 11
        let inset = (isShort ? 1.0 : 1.5) * scale

        shape
            .fill(Self.body)
            .overlay(DoubleOutline(shape: shape, scale: scale))
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)

        if let symbol = Self.symbol(for: control.id) {
            Text(symbol)
                .font(.system(size: (control.id.hasPrefix("scene:") ? 8 : control.id == "record" || control.id == "play" ? 6 : 5.5) * scale, weight: .regular))
                .foregroundStyle(control.id == "record" ? Color(red: 0.93, green: 0.36, blue: 0.36) : Self.ink)
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY - (Self.secondaryLegend(for: control.id) == nil ? 0 : 1.2 * scale))
        }

        if control.id == "logo" {
            NovationMark()
                .fill(Self.ink)
                .frame(width: rect.width * 0.62, height: rect.height * 0.62)
                .position(x: rect.midX, y: rect.midY)
        }

        if control.id.hasPrefix("track:") {
            // Track Select buttons carry a short light bar instead of a legend.
            Capsule()
                .fill(Self.line.opacity(0.7))
                .frame(width: rect.width * 0.45, height: max(1.2, 0.7 * scale))
                .position(x: rect.midX, y: rect.midY)
        }

        if Self.legend(for: control.id) != nil || Self.secondaryLegend(for: control.id) != nil {
            VStack(alignment: .leading, spacing: (isShort ? 0.3 : 0.6) * scale) {
                if let legend = Self.legend(for: control.id) {
                    Text(legend)
                        .font(.system(size: (isShort ? 2.5 : 2.8) * scale, weight: .medium))
                        .foregroundStyle(Self.ink)
                }
                if Self.symbol(for: control.id) != nil, Self.legend(for: control.id) == nil {
                    Spacer(minLength: 0)
                }
                if let secondary = Self.secondaryLegend(for: control.id) {
                    Text(secondary)
                        .font(.system(size: (isShort ? 2.1 : 2.4) * scale, weight: .medium))
                        .foregroundStyle(Self.secondaryInk)
                }
            }
            .lineLimit(2)
            .minimumScaleFactor(0.6)
            .multilineTextAlignment(.leading)
            .frame(width: rect.width - 2 * inset, height: rect.height - 2 * inset, alignment: .topLeading)
            .position(x: rect.midX, y: rect.midY)
        }
    }
}

/// Two thin light lines with a body-coloured gap, matching the APC64 artwork's outlines.
private struct DoubleOutline<S: Shape>: View {
    let shape: S
    let scale: CGFloat

    var body: some View {
        let width = max(1.2, 0.75 * scale)
        shape.stroke(LaunchpadFaceplateArt.line, lineWidth: width)
            .overlay(shape.stroke(LaunchpadFaceplateArt.body, lineWidth: width / 3))
    }
}

/// Simplified Novation logo for the Logo button: a slanted bar beside a rounded "D" form.
private struct NovationMark: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let w = rect.width
        let h = rect.height
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * w, y: rect.minY + y * h) }
        // Left slanted bar.
        path.move(to: p(0.08, 0.52))
        path.addLine(to: p(0.48, 0.12))
        path.addLine(to: p(0.62, 0.26))
        path.addLine(to: p(0.22, 0.66))
        path.closeSubpath()
        // Right rounded block.
        path.move(to: p(0.32, 0.76))
        path.addLine(to: p(0.68, 0.40))
        path.addQuadCurve(to: p(0.84, 0.74), control: p(0.98, 0.52))
        path.addQuadCurve(to: p(0.48, 0.92), control: p(0.70, 0.96))
        path.closeSubpath()
        return path
    }
}
