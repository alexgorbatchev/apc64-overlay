import AppKit
import SwiftUI

enum FaceplateAssets {
    static let faceplateImage: NSImage? = {
        guard let url = Bundle.module.url(forResource: "apc64-faceplate", withExtension: "png") else {
            return nil
        }
        return NSImage(contentsOf: url)
    }()
}

enum ChamferCorner: Equatable {
    case topLeft, topRight, bottomLeft, bottomRight
}

enum CursorDirection: Equatable {
    case left, right, up, down
}

enum ControlShape: Equatable {
    case roundedRect(cornerRadius: CGFloat)
    case chamferedPad(ChamferCorner)
    case cursor(CursorDirection)
    case circle
    case rect
}

enum PointerSide: Equatable {
    case above, below, left, right

    var symbol: String {
        switch self {
        case .above: return "↓"
        case .below: return "↑"
        case .left: return "→"
        case .right: return "←"
        }
    }
}

struct ControlGeometry: Identifiable, Equatable {
    let id: String
    let rect: CGRect
    let shape: ControlShape
    let displayName: String
    let pointerSide: PointerSide
}

/// Exact Akai APC64 top-panel coordinates derived from the official User Guide vector diagram.
enum FaceplateLayout {
    /// Tight-cropped viewBox (1.0pt margin around chassis outline).
    private static let cropShift: CGFloat = 3.0
    static let canvasSize = CGSize(width: 505.039, height: 369.559)
    static let aspectRatio: CGFloat = canvasSize.width / canvasSize.height

    static let padOrigin = CGPoint(x: 127.317 - cropShift, y: 47.683 - cropShift)
    static let padSize = CGSize(width: 28.48, height: 28.46)
    static let padStepX: CGFloat = 32.537
    static let padStepY: CGFloat = 32.537

    static func padRect(_ row: Int, _ column: Int) -> CGRect {
        CGRect(
            x: padOrigin.x + padStepX * CGFloat(column),
            y: padOrigin.y + padStepY * CGFloat(row),
            width: padSize.width,
            height: padSize.height
        )
    }

    static func pad(_ row: Int, _ column: Int) -> CGPoint {
        let rect = padRect(row, column)
        return CGPoint(x: rect.midX, y: rect.midY)
    }

    static let controls: [ControlGeometry] = buildControls()

    static let controlsByID: [String: ControlGeometry] = Dictionary(
        uniqueKeysWithValues: controls.map { ($0.id, $0) }
    )

    static func control(for id: String) -> ControlGeometry? {
        controlsByID[id]
    }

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

struct ControlOutlineShape: Shape {
    let kind: ControlShape
    let scale: CGFloat

    func path(in rect: CGRect) -> Path {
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

struct FaceplateView: View {
    @ObservedObject var model: OverlayModel
    @ObservedObject var resources: AppResourceMonitor
    var showAlignmentOverlay: Bool = false

    private let accentYellow = Color(red: 1.0, green: 0.84, blue: 0.08)
    private let liveCyan = Color(red: 0.16, green: 0.84, blue: 0.98)
    private let modeGreen = Color(red: 0.24, green: 0.85, blue: 0.48)
    private let surfaceBG = Color(red: 0.075, green: 0.082, blue: 0.098)
    private let panelBG = Color(red: 0.105, green: 0.115, blue: 0.135)
    private let borderSubtle = Color.white.opacity(0.11)

    init(
        model: OverlayModel,
        resources: AppResourceMonitor,
        showAlignmentOverlay: Bool = false
    ) {
        self.model = model
        self.resources = resources
        self.showAlignmentOverlay = showAlignmentOverlay
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerBar
            HStack(alignment: .center, spacing: 14) {
                hardwareCanvas
                sidebar
            }
        }
        .padding(14)
        .background(surfaceBG)
        .foregroundStyle(.white)
    }

    private var statusColor: Color {
        switch model.ownership {
        case .activeDAW: return modeGreen
        case .passive: return accentYellow
        case .offline: return Color(white: 0.56)
        }
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Text("APC64 OVERLAY")
                    .font(.system(size: 13, weight: .black, design: .rounded))
                    .tracking(0.5)

                HStack(spacing: 5) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 6, height: 6)
                    Text("\(model.ownership.badgeLabel) · \(model.sourceCount) PORT\(model.sourceCount == 1 ? "" : "S")")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(model.ownership == .offline ? Color(white: 0.72) : statusColor)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.white.opacity(0.06), in: Capsule())
                .overlay(Capsule().stroke(borderSubtle, lineWidth: 1))
            }

            Spacer(minLength: 12)

            Text(resources.formattedReadout)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(Color(white: 0.66))
                .lineLimit(1)
                .frame(minWidth: 170, alignment: .trailing)

            Button {
                model.shutdown()
                NSApp.terminate(nil)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color(white: 0.76))
                    .frame(width: 22, height: 22)
                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(borderSubtle, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .help("Quit APC64 Overlay")
            .accessibilityLabel("Quit APC64 Overlay")
        }
    }

    private var hardwareCanvas: some View {
        GeometryReader { proxy in
            let scaleX = proxy.size.width / FaceplateLayout.canvasSize.width
            let scaleY = proxy.size.height / FaceplateLayout.canvasSize.height
            let scale = min(scaleX, scaleY)

            ZStack(alignment: .topLeading) {
                if let nsImage = FaceplateAssets.faceplateImage {
                    Image(nsImage: nsImage)
                        .resizable()
                        .interpolation(.high)
                        .antialiased(true)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                } else {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color(red: 0.08, green: 0.09, blue: 0.11))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(borderSubtle))
                }

                // Live touch strip levels
                ForEach(1...8, id: \.self) { stripIndex in
                    if let level = model.stripValues[stripIndex], level > 0.005 {
                        let id = APC64Protocol.stripControlID(forHardwareIndex: stripIndex - 1)
                        if let control = FaceplateLayout.control(for: id) {
                            let scaled = scaleRect(control.rect, by: scale)
                            let barHeight = max(2, (scaled.height - 4 * scale) * CGFloat(min(1, max(0, level))))
                            RoundedRectangle(cornerRadius: 1.5 * scale)
                                .fill(liveCyan.opacity(0.32))
                                .frame(width: max(2, scaled.width - 4 * scale), height: barHeight)
                                .position(x: scaled.midX, y: scaled.maxY - 2 * scale - barHeight / 2)
                        }
                    }
                }

                // Active hardware mode indicator (subtle green rim unless it is the yellow tutor target)
                if let modeID = model.deviceMode?.controlID,
                   modeID != model.target.id,
                   let modeControl = FaceplateLayout.control(for: modeID) {
                    let scaled = scaleRect(modeControl.rect, by: scale)
                    ControlOutlineShape(kind: modeControl.shape, scale: scale)
                        .fill(modeGreen.opacity(0.14))
                        .overlay(
                            ControlOutlineShape(kind: modeControl.shape, scale: scale)
                                .stroke(modeGreen.opacity(0.85), lineWidth: max(1.6, 1.4 * scale))
                        )
                        .frame(width: scaled.width, height: scaled.height)
                        .position(x: scaled.midX, y: scaled.midY)
                }

                // Live physically held controls
                ForEach(Array(model.heldControls).sorted(), id: \.self) { heldID in
                    if let heldControl = FaceplateLayout.control(for: heldID) {
                        let scaled = scaleRect(heldControl.rect, by: scale)
                        ControlOutlineShape(kind: heldControl.shape, scale: scale)
                            .fill(liveCyan.opacity(0.14))
                            .overlay(
                                ControlOutlineShape(kind: heldControl.shape, scale: scale)
                                    .stroke(liveCyan, lineWidth: max(1.6, 1.5 * scale))
                            )
                            .frame(width: scaled.width, height: scaled.height)
                            .position(x: scaled.midX, y: scaled.midY)
                    }
                }

                if showAlignmentOverlay {
                    ForEach(FaceplateLayout.controls) { control in
                        let scaledRect = scaleRect(control.rect, by: scale)
                        ControlOutlineShape(kind: control.shape, scale: scale)
                            .fill(Color.cyan.opacity(0.14))
                            .overlay(
                                ControlOutlineShape(kind: control.shape, scale: scale)
                                    .stroke(Color.cyan.opacity(0.92), lineWidth: 1.0)
                            )
                            .frame(width: scaledRect.width, height: scaledRect.height)
                            .position(x: scaledRect.midX, y: scaledRect.midY)
                    }
                }

                if let active = FaceplateLayout.control(for: model.target.id) {
                    activeHighlight(for: active, scale: scale, bounds: proxy.size)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .aspectRatio(FaceplateLayout.aspectRatio, contentMode: .fit)
        .frame(minWidth: 520, idealWidth: 660, maxWidth: .infinity)
    }

    @ViewBuilder
    private func activeHighlight(for control: ControlGeometry, scale: CGFloat, bounds: CGSize) -> some View {
        let scaled = scaleRect(control.rect, by: scale)
        let isTopRow = control.rect.minY < 25
        let isTrackSelect = control.id.hasPrefix("track:")
        let badgeSize: CGSize = isTopRow
            ? CGSize(width: max(15, min(20, 15.5 * scale)), height: max(8.5, min(11.5, 8.6 * scale)))
            : CGSize(width: max(13.5, min(19, 13.8 * scale)), height: max(13.5, min(19, 13.8 * scale)))
        let badgeGap: CGFloat = isTopRow
            ? 1.2 * scale
            : isTrackSelect ? 9.2 * scale : 3.2 * scale
        let badgeCenter = pointerCenter(
            for: scaled,
            side: control.pointerSide,
            badgeSize: badgeSize,
            gap: badgeGap,
            bounds: bounds
        )

        ZStack {
            ControlOutlineShape(kind: control.shape, scale: scale)
                .fill(accentYellow.opacity(0.15))
                .overlay(
                    ControlOutlineShape(kind: control.shape, scale: scale)
                        .stroke(accentYellow, lineWidth: max(2.2, 2.0 * scale))
                )
                .shadow(color: accentYellow.opacity(0.75), radius: 6, x: 0, y: 0)
                .frame(width: scaled.width, height: scaled.height)
                .position(x: scaled.midX, y: scaled.midY)

            Text(control.pointerSide.symbol)
                .font(.system(size: isTopRow ? max(8.5, badgeSize.height * 0.82) : max(9.5, badgeSize.height * 0.62), weight: .black))
                .foregroundStyle(.black)
                .frame(width: badgeSize.width, height: badgeSize.height)
                .background(accentYellow, in: RoundedRectangle(cornerRadius: isTopRow ? 3 : 4))
                .overlay(RoundedRectangle(cornerRadius: isTopRow ? 3 : 4).stroke(Color.black.opacity(0.65), lineWidth: 1))
                .shadow(color: .black.opacity(0.65), radius: 3, x: 0, y: 1)
                .position(badgeCenter)
        }
        .zIndex(20)
    }

    private func scaleRect(_ rect: CGRect, by scale: CGFloat) -> CGRect {
        CGRect(
            x: rect.origin.x * scale,
            y: rect.origin.y * scale,
            width: rect.size.width * scale,
            height: rect.size.height * scale
        )
    }

    private func pointerCenter(
        for rect: CGRect,
        side: PointerSide,
        badgeSize: CGSize,
        gap: CGFloat,
        bounds: CGSize
    ) -> CGPoint {
        let halfW = badgeSize.width / 2
        let halfH = badgeSize.height / 2
        let raw: CGPoint
        switch side {
        case .above:
            raw = CGPoint(x: rect.midX, y: rect.minY - gap - halfH)
        case .below:
            raw = CGPoint(x: rect.midX, y: rect.maxY + gap + halfH)
        case .left:
            raw = CGPoint(x: rect.minX - gap - halfW, y: rect.midY)
        case .right:
            raw = CGPoint(x: rect.maxX + gap + halfW, y: rect.midY)
        }
        return CGPoint(
            x: min(max(raw.x, halfW + 1), bounds.width - halfW - 1),
            y: min(max(raw.y, halfH + 1), bounds.height - halfH - 1)
        )
    }

    private var sidebar: some View {
        let activeControl = FaceplateLayout.control(for: model.target.id)
        let isTargeted = activeControl != nil

        return VStack(alignment: .leading, spacing: 11) {
            // 1. Tutor guidance target
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Text("NEXT CONTROL")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color(white: 0.66))
                        .tracking(0.6)
                        .layoutPriority(1)
                    Spacer(minLength: 4)
                    Text(activeControl?.displayName ?? "IDLE")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(isTargeted ? .black : Color(white: 0.72))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            isTargeted ? accentYellow : Color.white.opacity(0.09),
                            in: RoundedRectangle(cornerRadius: 4)
                        )
                        .lineLimit(1)
                }

                Text(model.target.instruction)
                    .font(.system(size: 14.5, weight: .bold))
                    .foregroundStyle(isTargeted ? accentYellow : .white)
                    .lineLimit(3)
                    .minimumScaleFactor(0.82)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 22, alignment: .topLeading)
            }

            Divider().overlay(borderSubtle)

            // 2. Live hardware & proxy state
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Text("DEVICE STATE")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color(white: 0.66))
                        .tracking(0.6)
                    Spacer()
                    if model.heldControls.contains("shift") {
                        Text("SHIFT")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(liveCyan, in: RoundedRectangle(cornerRadius: 3))
                    }
                }

                VStack(spacing: 5) {
                    HStack(spacing: 6) {
                        telemetryCell(
                            label: "MODE",
                            value: model.deviceMode?.displayName ?? "—",
                            tint: model.deviceMode != nil ? modeGreen : Color(white: 0.62)
                        )
                        telemetryCell(
                            label: "PROXY",
                            value: model.ownership.badgeLabel,
                            tint: statusColor
                        )
                    }
                    HStack(spacing: 6) {
                        telemetryCell(
                            label: "PORTS",
                            value: "\(model.sourceCount) IN · \(model.destinationCount) OUT",
                            tint: Color(white: 0.86)
                        )
                        telemetryCell(
                            label: "FIRMWARE",
                            value: model.identity?.firmware ?? "—",
                            tint: Color(white: 0.86)
                        )
                    }
                }
            }

            Divider().overlay(borderSubtle)

            // 3. Live decoded event stream (hands-free telemetry)
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Text("LIVE EVENTS")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color(white: 0.66))
                        .tracking(0.6)
                    Spacer()
                    Text(model.events.first.map { "#\($0.seq)" } ?? "QUIET")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color(white: 0.68))
                }

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 5) {
                        if model.events.isEmpty {
                            Text("Listening for APC64 MIDI & SysEx")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(Color(white: 0.72))
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            ForEach(Array(model.events.prefix(16).enumerated()), id: \.element.id) { index, event in
                                HStack(alignment: .firstTextBaseline, spacing: 5) {
                                    Text(event.source)
                                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                        .foregroundStyle(sourceTint(event.source))
                                        .frame(width: 36, alignment: .leading)
                                        .lineLimit(1)
                                    Text(event.message)
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(index == 0 ? Color.white : Color(white: max(0.56, 0.82 - Double(index) * 0.03)))
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(8)
                .background(Color.black.opacity(0.32), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(borderSubtle, lineWidth: 1))
            }
        }
        .padding(12)
        .frame(width: 236, alignment: .leading)
        .background(panelBG, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(borderSubtle, lineWidth: 1))
    }

    private func telemetryCell(label: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 8.5, weight: .bold))
                .foregroundStyle(Color(white: 0.58))
                .tracking(0.4)
            Text(value)
                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(Color.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(borderSubtle, lineWidth: 1))
    }

    private func sourceTint(_ source: String) -> Color {
        switch source {
        case "DAW": return liveCyan
        case "Notes": return accentYellow
        case "Custom": return Color(red: 0.78, green: 0.56, blue: 1.0)
        case "Proxy": return modeGreen
        default: return Color(white: 0.72)
        }
    }
}
