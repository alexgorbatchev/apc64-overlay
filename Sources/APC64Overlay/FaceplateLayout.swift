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

    /// Exact 9 LED indicator dot centers beside each Touch Strip (1...8), ordered bottom (0) to top (8).
    static func stripLEDDots(for stripIndex: Int) -> [CGPoint] {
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

    static let stripLEDDotDiameter: CGFloat = 2.65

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
    private let holdOrange = Color(red: 1.0, green: 0.54, blue: 0.12)
    private let liveCyan = Color(red: 0.16, green: 0.84, blue: 0.98)
    private let modeGreen = Color(red: 0.24, green: 0.85, blue: 0.48)
    private let oledPhosphor = Color(red: 0.78, green: 0.95, blue: 1.0)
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
        HStack(alignment: .center, spacing: 12) {
            hardwareCanvas
            sidebar
        }
        .padding(10)
        .background(Color.clear)
        .foregroundStyle(.white)
    }

    private var statusColor: Color {
        switch model.ownership {
        case .activeDAW: return modeGreen
        case .passive: return accentYellow
        case .offline: return Color(white: 0.56)
        }
    }

    private var hardwareCanvas: some View {
        GeometryReader { proxy in
            let scaleX = proxy.size.width / FaceplateLayout.canvasSize.width
            let scaleY = proxy.size.height / FaceplateLayout.canvasSize.height
            let scale = min(scaleX, scaleY)
            let holdSet = Set(model.activeHoldControls)
            let primaryList = model.activePrimaryControls
            let primarySet = Set(primaryList)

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

                // Live or expected OLED screen readout rendered directly inside the hardware OLED glass
                if let oledControl = FaceplateLayout.control(for: "oled"),
                   let previewLines = oledDisplayPreviewLines, !previewLines.isEmpty {
                    let scaled = scaleRect(oledControl.rect, by: scale)
                    VStack(spacing: 1) {
                        ForEach(Array(previewLines.prefix(2).enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(AppFonts.font(size: max(5.5, 4.6 * scale), weight: .bold))
                                .foregroundStyle(oledPhosphor)
                                .lineLimit(1)
                                .minimumScaleFactor(0.55)
                        }
                    }
                    .padding(.horizontal, 2 * scale)
                    .frame(width: scaled.width, height: scaled.height)
                    .position(x: scaled.midX, y: scaled.midY)
                }

                // Live touch strip levels & 9 hardware side LED dots per strip
                ForEach(1...8, id: \.self) { stripIndex in
                    if let level = model.stripValues[stripIndex] {
                        let ledMode = model.stripLEDModes[stripIndex] ?? 1
                        let ledColor = stripDotColor(for: stripIndex, mode: ledMode)
                        let id = APC64Protocol.stripControlID(forHardwareIndex: stripIndex - 1)
                        if ledMode != 0, let control = FaceplateLayout.control(for: id) {
                            let scaled = scaleRect(control.rect, by: scale)
                            let innerHeight = scaled.height - 4 * scale
                            let innerWidth = max(2, scaled.width - 4 * scale)
                            let clamped = CGFloat(min(1, max(0, level)))
                            if ledMode == 3 || ledMode == 4 {
                                // Bipolar bar from center (0.5) toward clamped level
                                let centerY = scaled.maxY - 2 * scale - innerHeight * 0.5
                                let targetY = scaled.maxY - 2 * scale - innerHeight * clamped
                                let barHeight = max(2, abs(targetY - centerY))
                                RoundedRectangle(cornerRadius: 1.5 * scale)
                                    .fill(ledColor.opacity(0.26))
                                    .frame(width: innerWidth, height: barHeight)
                                    .position(x: scaled.midX, y: (centerY + targetY) / 2)
                            } else if clamped > 0.005 {
                                let barHeight = max(2, innerHeight * clamped)
                                RoundedRectangle(cornerRadius: 1.5 * scale)
                                    .fill(ledColor.opacity(0.26))
                                    .frame(width: innerWidth, height: barHeight)
                                    .position(x: scaled.midX, y: scaled.maxY - 2 * scale - barHeight / 2)
                            }
                        }

                        // Light the exact 9 hardware LED dots beside the strip matching level & mode
                        let dots = FaceplateLayout.stripLEDDots(for: stripIndex)
                        let dotDiameter = max(2.8, FaceplateLayout.stripLEDDotDiameter * scale)
                        ForEach(0..<dots.count, id: \.self) { dotIdx in
                            if isStripDotLit(dotIndex: dotIdx, level: level, mode: ledMode) {
                                let center = CGPoint(x: dots[dotIdx].x * scale, y: dots[dotIdx].y * scale)
                                Circle()
                                    .fill(ledColor)
                                    .overlay(Circle().fill(Color.white.opacity(0.55)).padding(dotDiameter * 0.28))
                                    .shadow(color: ledColor.opacity(0.95), radius: 2.5 * scale, x: 0, y: 0)
                                    .frame(width: dotDiameter, height: dotDiameter)
                                    .position(center)
                            }
                        }
                    }
                }

                // Lights mirrored from the device: host-drawn Session LEDs and Custom-view project colours
                DeviceLightsLayer(lights: model.deviceLights, scale: scale)

                // Active hardware mode indicator (subtle green rim unless highlighted by tutor)
                if let modeID = model.deviceMode?.controlID,
                   !primarySet.contains(modeID),
                   !holdSet.contains(modeID),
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

                // Live physically held controls (including calibrated Note-mode pads)
                ForEach(Array(model.allHeldControlsForHUD).sorted(), id: \.self) { heldID in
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

                // Combo HOLD controls (orange outline + HOLD pill)
                ForEach(model.activeHoldControls, id: \.self) { holdID in
                    if let control = FaceplateLayout.control(for: holdID) {
                        holdHighlight(for: control, scale: scale, bounds: proxy.size)
                    }
                }

                // Primary target controls (yellow outline + pointer + optional expected color dot)
                ForEach(Array(primaryList.enumerated()), id: \.element) { idx, controlID in
                    if let control = FaceplateLayout.control(for: controlID) {
                        activeHighlight(
                            for: control,
                            scale: scale,
                            bounds: proxy.size,
                            showPointer: idx == 0 || primaryList.count <= 2,
                            expectedColorRaw: model.activeExpectedColor
                        )
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .aspectRatio(FaceplateLayout.aspectRatio, contentMode: .fit)
        .frame(minWidth: 520, idealWidth: 660, maxWidth: .infinity)
    }

    private var oledDisplayPreviewLines: [String]? {
        if let expected = model.activeExpectedOled, !expected.isEmpty {
            return expected.split(separator: "\n").map(String.init)
        }
        if !model.oledLines.isEmpty {
            return model.oledLines.sorted(by: { $0.key < $1.key }).map(\.value)
        }
        return nil
    }

    private func stripDotColor(for stripIndex: Int, mode: UInt8) -> Color {
        if let paletteIndex = model.stripLEDColors[stripIndex] {
            return ExpectedColorPalette.paletteColor(paletteIndex)
        }
        switch mode {
        case 2, 4:
            return Color(red: 1.0, green: 0.27, blue: 0.27)
        default:
            return liveCyan
        }
    }

    private func isStripDotLit(dotIndex: Int, level: Double, mode: UInt8) -> Bool {
        let clamped = min(1.0, max(0.0, level))
        switch mode {
        case 0:
            return false
        case 3, 4:
            // Bipolar around center dot (index 4)
            let target = Int((clamped * 8.0).rounded())
            return (min(4, target)...max(4, target)).contains(dotIndex)
        default:
            // Bar fill from bottom (0) upward aligned with the strip fill level
            guard clamped > 0.005 else { return false }
            let dotLevel = Double(dotIndex) / 8.0
            return dotLevel <= clamped + 0.04
        }
    }

    @ViewBuilder
    private func holdHighlight(for control: ControlGeometry, scale: CGFloat, bounds: CGSize) -> some View {
        let scaled = scaleRect(control.rect, by: scale)
        let badgeSize = CGSize(width: max(28, min(36, 26 * scale)), height: max(12, min(15, 11.5 * scale)))
        let badgeCenter = pointerCenter(
            for: scaled,
            side: control.pointerSide,
            badgeSize: badgeSize,
            gap: 3.0 * scale,
            bounds: bounds
        )

        ZStack {
            ControlOutlineShape(kind: control.shape, scale: scale)
                .fill(holdOrange.opacity(0.10))
                .overlay(
                    ControlOutlineShape(kind: control.shape, scale: scale)
                        .stroke(holdOrange, lineWidth: max(2.0, 1.8 * scale))
                )
                .shadow(color: holdOrange.opacity(0.70), radius: 5, x: 0, y: 0)
                .frame(width: scaled.width, height: scaled.height)
                .position(x: scaled.midX, y: scaled.midY)

            Text("HOLD")
                .font(AppFonts.font(size: max(7.5, badgeSize.height * 0.62), weight: .black))
                .foregroundStyle(.black)
                .frame(width: badgeSize.width, height: badgeSize.height)
                .background(holdOrange, in: RoundedRectangle(cornerRadius: 3.5))
                .overlay(RoundedRectangle(cornerRadius: 3.5).stroke(Color.black.opacity(0.65), lineWidth: 1))
                .position(badgeCenter)
        }
        .zIndex(19)
    }

    @ViewBuilder
    private func activeHighlight(
        for control: ControlGeometry,
        scale: CGFloat,
        bounds: CGSize,
        showPointer: Bool = true,
        expectedColorRaw: String? = nil
    ) -> some View {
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
        let resolvedExpected = expectedColorRaw.map(ExpectedColorPalette.resolve)
        let isPad = control.id.hasPrefix("pad:")
        let fillTint = resolvedExpected.map { $0.color.opacity(isPad ? 0.58 : 0.16) } ?? accentYellow.opacity(isPad ? 0.16 : 0.10)

        ZStack {
            ControlOutlineShape(kind: control.shape, scale: scale)
                .fill(fillTint)
                .overlay(
                    ControlOutlineShape(kind: control.shape, scale: scale)
                        .stroke(accentYellow, lineWidth: max(2.2, 2.0 * scale))
                        .shadow(color: accentYellow.opacity(0.70), radius: 5, x: 0, y: 0)
                )
                .frame(width: scaled.width, height: scaled.height)
                .position(x: scaled.midX, y: scaled.midY)

            if showPointer {
                Text(control.pointerSide.symbol)
                    .font(.system(size: isTopRow ? max(8.5, badgeSize.height * 0.82) : max(9.5, badgeSize.height * 0.62), weight: .black))
                    .foregroundStyle(.black)
                    .frame(width: badgeSize.width, height: badgeSize.height)
                    .background(accentYellow, in: RoundedRectangle(cornerRadius: isTopRow ? 3 : 4))
                    .overlay(RoundedRectangle(cornerRadius: isTopRow ? 3 : 4).stroke(Color.black.opacity(0.65), lineWidth: 1))
                    .position(badgeCenter)
            }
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
        let isTargeted = !model.activePrimaryControls.isEmpty || !model.activeHoldControls.isEmpty
        let activeSequence = model.sequence
        let currentStep = activeSequence?.currentStep

        return VStack(alignment: .leading, spacing: 9) {
            // 1. Top row: Sequence/Control header + Close button (top-right of sidebar)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    if let seq = activeSequence {
                        Text("STEP \(seq.currentIndex + 1)/\(seq.steps.count)")
                            .font(AppFonts.font(size: 10, weight: .bold))
                            .foregroundStyle(accentYellow)
                            .tracking(0.5)
                            .layoutPriority(1)
                    } else {
                        Text("NEXT CONTROL")
                            .font(AppFonts.font(size: 10, weight: .bold))
                            .foregroundStyle(Color(white: 0.66))
                            .tracking(0.6)
                            .layoutPriority(1)
                    }

                    Spacer(minLength: 4)

                    if activeSequence == nil {
                        Text(activeControl?.displayName ?? "IDLE")
                            .font(AppFonts.font(size: 9.5, weight: .bold))
                            .foregroundStyle(isTargeted ? .black : Color(white: 0.72))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                isTargeted ? accentYellow : Color.white.opacity(0.09),
                                in: RoundedRectangle(cornerRadius: 4)
                            )
                            .lineLimit(1)
                    }

                    Button {
                        Task { await model.toggleManualByUser() }
                    } label: {
                        Image(systemName: model.manualView == nil ? "book.closed" : "book.fill")
                            .font(AppFonts.font(size: 9.5, weight: .bold))
                            .foregroundStyle(model.manualView == nil ? Color(white: 0.76) : accentYellow)
                            .frame(width: 20, height: 20)
                            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 5))
                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(borderSubtle, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .help(model.manualView == nil ? "Open the APC64 User Guide" : "Close the APC64 User Guide")
                    .accessibilityLabel(model.manualView == nil ? "Open manual" : "Close manual")

                    Button {
                        model.shutdown()
                        NSApp.terminate(nil)
                    } label: {
                        Image(systemName: "xmark")
                            .font(AppFonts.font(size: 9.5, weight: .bold))
                            .foregroundStyle(Color(white: 0.76))
                            .frame(width: 20, height: 20)
                            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 5))
                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(borderSubtle, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .help("Quit APC64 Overlay")
                    .accessibilityLabel("Quit APC64 Overlay")
                }

                Text(currentStep?.instruction ?? model.target.instruction)
                    .font(AppFonts.font(size: 13.5, weight: .bold))
                    .foregroundStyle(isTargeted ? accentYellow : .white)
                    .lineLimit(3)
                    .minimumScaleFactor(0.82)
                    .fixedSize(horizontal: false, vertical: true)

                // Combo chips (e.g. HOLD SHIFT + PRESS QUANTIZE)
                if let step = currentStep, (!step.hold.isEmpty || step.controls.count > 1) {
                    HStack(spacing: 4) {
                        ForEach(step.hold, id: \.self) { id in
                            let name = FaceplateLayout.control(for: id)?.displayName ?? id.uppercased()
                            Text("HOLD \(name)")
                                .font(AppFonts.font(size: 8.5, weight: .bold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(holdOrange, in: RoundedRectangle(cornerRadius: 3.5))
                                .lineLimit(1)
                        }
                        if !step.hold.isEmpty && !step.controls.isEmpty {
                            Text("+")
                                .font(AppFonts.font(size: 9.5, weight: .bold))
                                .foregroundStyle(Color(white: 0.7))
                        }
                        ForEach(step.controls.prefix(2), id: \.self) { id in
                            let name = FaceplateLayout.control(for: id)?.displayName ?? id.uppercased()
                            Text(name)
                                .font(AppFonts.font(size: 8.5, weight: .bold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(accentYellow, in: RoundedRectangle(cornerRadius: 3.5))
                                .lineLimit(1)
                        }
                    }
                }

                // Expected hardware outcome (color, OLED readout, note)
                if let step = currentStep,
                   step.expectedColor != nil || step.expectedOled != nil || step.expectedText != nil {
                    VStack(alignment: .leading, spacing: 4) {
                        if let rawColor = step.expectedColor {
                            let resolved = ExpectedColorPalette.resolve(rawColor)
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(resolved.color)
                                    .frame(width: 7, height: 7)
                                    .overlay(Circle().stroke(Color.white.opacity(0.45), lineWidth: 0.5))
                                Text("LED: \(resolved.label)")
                                    .font(AppFonts.font(size: 9.5, weight: .semibold))
                                    .foregroundStyle(Color(white: 0.88))
                            }
                        }
                        if let oled = step.expectedOled {
                            HStack(spacing: 5) {
                                Text("OLED")
                                    .font(AppFonts.font(size: 8, weight: .bold))
                                    .foregroundStyle(Color(white: 0.58))
                                Text(oled.replacingOccurrences(of: "\n", with: " / "))
                                    .font(AppFonts.font(size: 9.5, weight: .semibold))
                                    .foregroundStyle(oledPhosphor)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                        }
                        if let note = step.expectedText {
                            Text(note)
                                .font(AppFonts.font(size: 9.5))
                                .foregroundStyle(Color(white: 0.78))
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .background(Color.black.opacity(0.32), in: RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(borderSubtle, lineWidth: 1))
                }

                // Multi-step sequence list
                if let seq = activeSequence, seq.steps.count > 1 {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(seq.steps) { step in
                            let isCurrent = (step.index - 1) == seq.currentIndex
                            HStack(spacing: 5) {
                                if step.completed {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(AppFonts.font(size: 9))
                                        .foregroundStyle(modeGreen)
                                        .frame(width: 12)
                                } else {
                                    Text("\(step.index)")
                                        .font(AppFonts.font(size: 8.5, weight: .bold))
                                        .foregroundStyle(isCurrent ? .black : Color(white: 0.62))
                                        .frame(width: 12, height: 12)
                                        .background(
                                            isCurrent ? accentYellow : Color.white.opacity(0.08),
                                            in: Circle()
                                        )
                                }
                                Text(step.instruction)
                                    .font(AppFonts.font(size: 9.5, weight: isCurrent ? .semibold : .regular))
                                    .foregroundStyle(
                                        step.completed
                                            ? Color(white: 0.52)
                                            : (isCurrent ? Color.white : Color(white: 0.68))
                                    )
                                    .strikethrough(step.completed, color: Color(white: 0.45))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2.5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                isCurrent ? Color.white.opacity(0.07) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 4)
                            )
                        }
                    }
                }
            }

            Divider().overlay(borderSubtle)

            // 2. Live hardware & proxy state
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Text("DEVICE STATE")
                        .font(AppFonts.font(size: 9.5, weight: .bold))
                        .foregroundStyle(Color(white: 0.66))
                        .tracking(0.6)
                    Spacer()
                    if model.calibrationPhase != .idle {
                        Text("CAL")
                            .font(AppFonts.font(size: 8.5, weight: .bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(accentYellow, in: RoundedRectangle(cornerRadius: 3))
                            .lineLimit(1)
                    }
                    if let chord = model.currentChord {
                        Text(chord.symbol)
                            .font(AppFonts.font(size: 8.5, weight: .bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(modeGreen, in: RoundedRectangle(cornerRadius: 3))
                            .lineLimit(1)
                    }
                    if model.heldControls.contains("shift") {
                        Text("SHIFT")
                            .font(AppFonts.font(size: 8.5, weight: .bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(liveCyan, in: RoundedRectangle(cornerRadius: 3))
                    }
                }

                VStack(spacing: 4) {
                    HStack(spacing: 5) {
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
                    HStack(spacing: 5) {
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

            // 3. Live decoded event stream
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("LIVE EVENTS")
                        .font(AppFonts.font(size: 9.5, weight: .bold))
                        .foregroundStyle(Color(white: 0.66))
                        .tracking(0.6)
                    Spacer()
                    Text(model.events.first.map { "#\($0.seq)" } ?? "QUIET")
                        .font(AppFonts.font(size: 9, weight: .semibold))
                        .foregroundStyle(Color(white: 0.68))
                }

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 4) {
                        if model.events.isEmpty {
                            Text("Listening for MIDI & SysEx")
                                .font(AppFonts.font(size: 9.5))
                                .foregroundStyle(Color(white: 0.70))
                                .lineLimit(1)
                        } else {
                            ForEach(Array(model.events.prefix(16).enumerated()), id: \.element.id) { index, event in
                                HStack(alignment: .firstTextBaseline, spacing: 5) {
                                    Text(event.source)
                                        .font(AppFonts.font(size: 9, weight: .bold))
                                        .foregroundStyle(sourceTint(event.source))
                                        .frame(width: 34, alignment: .leading)
                                        .lineLimit(1)
                                    Text(event.message)
                                        .font(AppFonts.font(size: 9.5))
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
                .padding(7)
                .background(Color.black.opacity(0.32), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(borderSubtle, lineWidth: 1))
            }

            // 4. Compact footer: live connection dot + local App CPU/RAM
            HStack(spacing: 5) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 5, height: 5)
                Text(model.ownership.badgeLabel)
                    .font(AppFonts.font(size: 8.5, weight: .semibold))
                    .foregroundStyle(model.ownership == .offline ? Color(white: 0.60) : statusColor)
                Spacer(minLength: 4)
                Text(resources.formattedReadout)
                    .font(AppFonts.font(size: 8.5, weight: .medium))
                    .foregroundStyle(Color(white: 0.58))
                    .lineLimit(1)
            }
            .padding(.top, 1)
        }
        .padding(10)
        .frame(width: 256, alignment: .leading)
        .background(panelBG.opacity(0.96), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.16), lineWidth: 1))
    }

    private func telemetryCell(label: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 1.5) {
            Text(label)
                .font(AppFonts.font(size: 8, weight: .bold))
                .foregroundStyle(Color(white: 0.58))
                .tracking(0.4)
            Text(value)
                .font(AppFonts.font(size: 10, weight: .bold))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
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

/// Draws mirrored device lights onto their controls. Animated lights (pulse, blink) redraw on
/// a timeline only while at least one is present.
struct DeviceLightsLayer: View {
    let lights: [String: DeviceLight]
    let scale: CGFloat

    var body: some View {
        let animated = lights.values.contains { $0.animation != .steady }
        if animated {
            TimelineView(.periodic(from: .now, by: 1.0 / 30)) { context in
                lightsView(at: context.date.timeIntervalSinceReferenceDate)
            }
        } else {
            lightsView(at: 0)
        }
    }

    /// Brightness factor of a light at time `t`: steady lights hold their level, pulses swing
    /// smoothly between 15% and full, blinks switch fully on and off.
    static func intensity(_ light: DeviceLight, at t: TimeInterval) -> Double {
        switch light.animation {
        case .steady:
            return light.level
        case .pulse(let period):
            let phase = (t.truncatingRemainder(dividingBy: period)) / period
            return 0.15 + 0.85 * (0.5 - 0.5 * cos(phase * 2 * .pi))
        case .blink(let period):
            return t.truncatingRemainder(dividingBy: period) < period / 2 ? 1 : 0
        }
    }

    /// The light's colour scaled toward black by `factor` (0…1).
    static func dimmed(_ rgb: [UInt8], by factor: Double) -> Color {
        let f = min(1, max(0, factor))
        return Color(red: Double(rgb[0]) / 255 * f, green: Double(rgb[1]) / 255 * f, blue: Double(rgb[2]) / 255 * f)
    }

    private func lightsView(at t: TimeInterval) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(lights.keys.sorted(), id: \.self) { id in
                if let light = lights[id], let control = FaceplateLayout.control(for: id) {
                    let rect = CGRect(
                        x: control.rect.minX * scale,
                        y: control.rect.minY * scale,
                        width: control.rect.width * scale,
                        height: control.rect.height * scale
                    )
                    let color = Color(red: Double(light.rgb[0]) / 255, green: Double(light.rgb[1]) / 255, blue: Double(light.rgb[2]) / 255)
                    let amount = Self.intensity(light, at: t)
                    // Dimming darkens the colour rather than fading it into the faceplate, so
                    // dim LEDs stay saturated, as on the hardware.
                    let dimmed = Self.dimmed(light.rgb, by: 0.22 + 0.78 * amount)
                    if id.hasPrefix("pad:") {
                        // Unlabelled pads glow solid and keep their bevel outline.
                        ControlOutlineShape(kind: control.shape, scale: scale)
                            .fill(dimmed)
                            .overlay(
                                ControlOutlineShape(kind: control.shape, scale: scale)
                                    .stroke(Color.white.opacity(0.28), lineWidth: max(1, 0.8 * scale))
                            )
                            .shadow(color: color.opacity(0.6 * amount), radius: 4 * scale * amount)
                            .frame(width: rect.width, height: rect.height)
                            .position(x: rect.midX, y: rect.midY)
                    } else {
                        // Buttons keep their printed label readable: a faint tint, a lit rim and a glow.
                        ControlOutlineShape(kind: control.shape, scale: scale)
                            .fill(color.opacity(0.05 + 0.13 * amount))
                            .overlay(
                                ControlOutlineShape(kind: control.shape, scale: scale)
                                    .stroke(dimmed, lineWidth: max(1.6, 1.5 * scale))
                            )
                            .shadow(color: color.opacity(0.75 * amount), radius: 4 * scale * amount)
                            .frame(width: rect.width, height: rect.height)
                            .position(x: rect.midX, y: rect.midY)
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }
}
