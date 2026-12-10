import OverlayCore
import SwiftUI

/// Drawn top panel of the Launchpad Pro [MK3]: body, unlit pads and buttons, and their printed
/// legends, laid out from `LaunchpadFaceplate` so highlights line up exactly.
public struct LaunchpadFaceplateArt: View {
    /// Points per millimetre.
    public let scale: CGFloat

    public init(scale: CGFloat) {
        self.scale = scale
    }

    /// Legends printed on buttons; arrows for the navigation keys and scene buttons.
    static func legend(for id: String) -> String? {
        switch id {
        case "left": return "◀"
        case "right": return "▶"
        case "up": return "▲"
        case "down": return "▼"
        case "logo": return nil
        case "shift": return "SHIFT"
        case "setup": return "SETUP"
        default:
            if id.hasPrefix("pad:") || id.hasPrefix("track:") { return nil }
            if id.hasPrefix("scene:") { return "▶" }
            return LaunchpadControls.displayName(for: id)
        }
    }

    public var body: some View {
        let faceplate = LaunchpadFaceplate.shared
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 7 * scale)
                .fill(LinearGradient(colors: [Color(white: 0.12), Color(white: 0.085)], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: 7 * scale).stroke(Color(white: 0.3), lineWidth: 1))
                .frame(width: faceplate.canvasSize.width * scale, height: faceplate.canvasSize.height * scale)

            ForEach(faceplate.controls) { control in
                let rect = CGRect(x: control.rect.minX * scale, y: control.rect.minY * scale, width: control.rect.width * scale, height: control.rect.height * scale)
                let isPad = control.id.hasPrefix("pad:")
                ControlOutlineShape(kind: control.shape, scale: scale)
                    .fill(isPad ? Color(white: 0.2) : Color(white: 0.15))
                    .overlay(
                        ControlOutlineShape(kind: control.shape, scale: scale)
                            .stroke(Color(white: isPad ? 0.36 : 0.32), lineWidth: max(0.8, 0.25 * scale))
                    )
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
                if let legend = Self.legend(for: control.id) {
                    Text(legend)
                        .font(AppFonts.font(size: max(4.5, legendSize(for: control) * scale), weight: .bold))
                        .foregroundStyle(Color(white: 0.86))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.5)
                        .frame(width: rect.width - 1.5 * scale, height: rect.height - 1 * scale)
                        .position(x: rect.midX, y: rect.midY)
                }
                if control.id.hasPrefix("track:") {
                    // Track Select buttons carry a short light bar instead of a legend.
                    Capsule()
                        .fill(Color(white: 0.42))
                        .frame(width: rect.width * 0.45, height: max(1.5, 0.9 * scale))
                        .position(x: rect.midX, y: rect.midY)
                }
            }
        }
        .frame(width: faceplate.canvasSize.width * scale, height: faceplate.canvasSize.height * scale, alignment: .topLeading)
    }

    private func legendSize(for control: ControlGeometry) -> CGFloat {
        if ["left", "right", "up", "down"].contains(control.id) || control.id.hasPrefix("scene:") { return 6.5 }
        if control.rect.height < 11 { return 2.9 }
        return 3.4
    }
}
