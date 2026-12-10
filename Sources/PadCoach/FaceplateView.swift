import AppKit
import APC64Kit
import LaunchpadKit
import OverlayCore
import SwiftUI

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
        switch model.hudDeviceInfo.status {
        case .hosting: return modeGreen
        case .observing: return accentYellow
        case .offline: return Color(white: 0.56)
        }
    }

    private var hardwareCanvas: some View {
        GeometryReader { proxy in
            let faceplate = model.activeFaceplate
            let scaleX = proxy.size.width / faceplate.canvasSize.width
            let scaleY = proxy.size.height / faceplate.canvasSize.height
            let scale = min(scaleX, scaleY)
            let isAPC64 = model.activeDevice == .apc64
            let holdSet = Set(model.activeHoldControls)
            let primaryList = model.activePrimaryControls
            let primarySet = Set(primaryList)

            ZStack(alignment: .topLeading) {
                if !isAPC64 {
                    LaunchpadFaceplateArt(scale: scale)
                } else if let nsImage = FaceplateAssets.faceplateImage {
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
                if isAPC64, let oledControl = FaceplateLayout.control(for: "oled"),
                   let previewLines = oledDisplayPreviewLines, !previewLines.isEmpty {
                    let scaled = scaleRect(oledControl.rect, by: scale)
                    VStack(spacing: 1) {
                        ForEach(Array(previewLines.prefix(3).enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(AppFonts.font(size: max(5.0, (previewLines.count > 2 ? 3.6 : 4.6) * scale), weight: .bold))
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
                    if isAPC64, let level = model.stripValues[stripIndex] {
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
                DeviceLightsLayer(lights: model.deviceLights, faceplate: faceplate, scale: scale)

                // Active hardware view (green fill; borders are reserved for controls to press)
                if let modeID = model.hudDeviceInfo.modeControlID,
                   !primarySet.contains(modeID),
                   !holdSet.contains(modeID),
                   let modeControl = faceplate.control(for: modeID) {
                    let scaled = scaleRect(modeControl.rect, by: scale)
                    ControlOutlineShape(kind: modeControl.shape, scale: scale)
                        .fill(modeGreen.opacity(0.34))
                        .frame(width: scaled.width, height: scaled.height)
                        .position(x: scaled.midX, y: scaled.midY)
                }

                // Live physically held controls (including calibrated Note-mode pads)
                ForEach(Array(model.allHeldControlsForHUD).sorted(), id: \.self) { heldID in
                    if let heldControl = faceplate.control(for: heldID) {
                        let scaled = scaleRect(heldControl.rect, by: scale)
                        ControlOutlineShape(kind: heldControl.shape, scale: scale)
                            .fill(liveCyan.opacity(0.45))
                            .frame(width: scaled.width, height: scaled.height)
                            .position(x: scaled.midX, y: scaled.midY)
                    }
                }

                if showAlignmentOverlay {
                    ForEach(faceplate.controls) { control in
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

                // A press that satisfied a step: green outline and a check, briefly
                if let ackID = model.acknowledgedControl, let control = faceplate.control(for: ackID) {
                    acknowledgedHighlight(for: control, scale: scale, bounds: proxy.size)
                }

                // Combo HOLD controls (orange outline + HOLD pill)
                let holdList = model.activeHoldControls
                let numbered = holdList.count + primaryList.count > 1
                ForEach(Array(holdList.enumerated()), id: \.element) { holdIdx, holdID in
                    if let control = faceplate.control(for: holdID) {
                        holdHighlight(for: control, scale: scale, bounds: proxy.size, order: numbered ? holdIdx + 1 : nil)
                    }
                }

                // Primary target controls (yellow outline + pointer + optional expected color dot)
                ForEach(Array(primaryList.enumerated()), id: \.element) { idx, controlID in
                    if let control = faceplate.control(for: controlID) {
                        activeHighlight(
                            for: control,
                            scale: scale,
                            bounds: proxy.size,
                            showPointer: true,
                            order: numbered ? holdList.count + idx + 1 : nil,
                            expectedColorRaw: model.activeExpectedColor
                        )
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .aspectRatio(model.activeFaceplate.aspectRatio, contentMode: .fit)
        .frame(minWidth: 520, idealWidth: 660, maxWidth: .infinity, alignment: .trailing)
    }

    private var oledDisplayPreviewLines: [String]? {
        if let expected = model.activeExpectedOled, !expected.isEmpty {
            return expected.split(separator: "\n").map(String.init)
        }
        if let lastRow = model.oledLines.keys.max() {
            // Keep each line on its own row: a blank line 2 must not pull line 3 up.
            return (0...lastRow).map { model.oledLines[$0] ?? "" }
        }
        return nil
    }

    private func stripDotColor(for stripIndex: Int, mode: UInt8) -> Color {
        if let paletteIndex = model.stripLEDColors[stripIndex] {
            return APC64Palette.swiftUIColor(for: paletteIndex)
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
    private func acknowledgedHighlight(for control: ControlGeometry, scale: CGFloat, bounds: CGSize) -> some View {
        let scaled = scaleRect(control.rect, by: scale)
        let badgeSize = CGSize(width: max(16, 15 * scale), height: max(16, 15 * scale))
        let badgeCenter = pointerCenter(for: scaled, side: control.pointerSide, badgeSize: badgeSize, gap: 3.0 * scale, bounds: bounds)
        ZStack {
            ControlOutlineShape(kind: control.shape, scale: scale)
                .fill(modeGreen.opacity(0.6))
                .frame(width: scaled.width, height: scaled.height)
                .position(x: scaled.midX, y: scaled.midY)
            Image(systemName: "checkmark")
                .font(.system(size: badgeSize.height * 0.62, weight: .black))
                .foregroundStyle(.black)
                .frame(width: badgeSize.width, height: badgeSize.height)
                .background(modeGreen, in: RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.black.opacity(0.65), lineWidth: 1))
                .position(badgeCenter)
        }
        .zIndex(21)
    }

    @ViewBuilder
    private func holdHighlight(for control: ControlGeometry, scale: CGFloat, bounds: CGSize, order: Int? = nil) -> some View {
        let scaled = scaleRect(control.rect, by: scale)
        let baseWidth = max(28, min(36, 26 * scale))
        let badgeSize = CGSize(width: order == nil ? baseWidth : baseWidth * 1.35, height: max(12, min(15, 11.5 * scale)))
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

            Text(order.map { "\($0) HOLD" } ?? "HOLD")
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
        order: Int? = nil,
        expectedColorRaw: String? = nil
    ) -> some View {
        let scaled = scaleRect(control.rect, by: scale)
        let isTopRow = control.rect.minY < 25
        let isTrackSelect = control.id.hasPrefix("track:")
        let baseBadge: CGSize = isTopRow
            ? CGSize(width: max(15, min(20, 15.5 * scale)), height: max(8.5, min(11.5, 8.6 * scale)))
            : CGSize(width: max(13.5, min(19, 13.8 * scale)), height: max(13.5, min(19, 13.8 * scale)))
        // A numbered badge ("1 ↓") gives the press order when a step has several controls.
        let badgeSize = order == nil ? baseBadge : CGSize(width: baseBadge.width * 1.9, height: max(baseBadge.height, 12 * min(scale, 1.4)))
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
                Text(order.map { "\($0) \(control.pointerSide.symbol)" } ?? control.pointerSide.symbol)
                    .font(.system(size: order != nil ? max(9.5, badgeSize.height * 0.72) : isTopRow ? max(8.5, badgeSize.height * 0.82) : max(9.5, badgeSize.height * 0.62), weight: .black))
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

    @State private var showDiagnostics = false

    private var sidebar: some View {
        let activeControl = model.activeFaceplate.control(for: model.target.id)
        let isTargeted = !model.activePrimaryControls.isEmpty || !model.activeHoldControls.isEmpty
        let activeSequence = model.sequence
        let currentStep = model.liveStep

        return VStack(alignment: .leading, spacing: 9) {
            // 1. Top row: Sequence/Control header + Close button (top-right of sidebar)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    if let seq = activeSequence {
                        Text(seq.isFinished ? "DONE \(seq.steps.count)/\(seq.steps.count)" : "STEP \(seq.currentIndex + 1)/\(seq.steps.count)")
                            .font(AppFonts.font(size: 10, weight: .bold))
                            .foregroundStyle(seq.isFinished ? liveCyan : accentYellow)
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
                    .help(model.manualView == nil ? "Open the \(model.manual.source.title)" : "Close the \(model.manual.source.title)")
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
                    .help("Quit PadCoach")
                    .accessibilityLabel("Quit PadCoach")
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
                        let chipNumbered = step.hold.count + step.controls.count > 1
                        ForEach(Array(step.hold.enumerated()), id: \.element) { holdIdx, id in
                            let name = model.activeCatalog.displayName(for: id) ?? id.uppercased()
                            Text(chipNumbered ? "\(holdIdx + 1) HOLD \(name)" : "HOLD \(name)")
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
                        ForEach(Array(step.controls.prefix(2).enumerated()), id: \.element) { idx, id in
                            let name = model.activeCatalog.displayName(for: id) ?? id.uppercased()
                            Text(chipNumbered ? "\(step.hold.count + idx + 1) \(name)" : name)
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
                                        .font(AppFonts.font(size: 10))
                                        .foregroundStyle(modeGreen)
                                        .frame(width: 13)
                                } else {
                                    Text("\(step.index)")
                                        .font(AppFonts.font(size: 9.5, weight: .bold))
                                        .foregroundStyle(isCurrent ? .black : Color(white: 0.62))
                                        .frame(width: 13, height: 13)
                                        .background(
                                            isCurrent ? accentYellow : Color.white.opacity(0.08),
                                            in: Circle()
                                        )
                                }
                                Text(step.instruction)
                                    .font(AppFonts.font(size: 10.5, weight: isCurrent ? .semibold : .regular))
                                    .foregroundStyle(
                                        step.completed
                                            ? Color(white: 0.52)
                                            : (isCurrent ? Color.white : Color(white: 0.68))
                                    )
                                    .strikethrough(step.completed, color: Color(white: 0.45))
                                    .lineLimit(2)
                                    .truncationMode(.tail)
                            }
                            .padding(.leading, 0)
                            .padding(.trailing, 5)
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

            Spacer(minLength: 0)

            Divider().overlay(borderSubtle)

            // 2. Diagnostics strip: device state and live events, opened with a click
            Button {
                withAnimation(.easeOut(duration: 0.15)) { showDiagnostics.toggle() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: showDiagnostics ? "chevron.down" : "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Color(white: 0.6))
                        .frame(width: 9)
                    Text("DEVICE")
                        .font(AppFonts.font(size: 9.5, weight: .bold))
                        .foregroundStyle(Color(white: 0.66))
                        .tracking(0.6)
                    Text(model.hudDeviceInfo.modeName ?? "—")
                        .font(AppFonts.font(size: 9.5, weight: .bold))
                        .foregroundStyle(model.hudDeviceInfo.modeName != nil ? modeGreen : Color(white: 0.62))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(model.events.first.map { "#\($0.seq)" } ?? "QUIET")
                        .font(AppFonts.font(size: 9, weight: .semibold))
                        .foregroundStyle(Color(white: 0.6))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(showDiagnostics ? "Hide device state and live events" : "Show device state and live events")

            if showDiagnostics {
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
                            value: model.hudDeviceInfo.modeName ?? "—",
                            tint: model.hudDeviceInfo.modeName != nil ? modeGreen : Color(white: 0.62)
                        )
                        telemetryCell(
                            label: "PROXY",
                            value: model.hudDeviceInfo.ownershipLabel,
                            tint: statusColor
                        )
                    }
                    HStack(spacing: 5) {
                        telemetryCell(
                            label: "PORTS",
                            value: model.hudDeviceInfo.ports,
                            tint: Color(white: 0.86)
                        )
                        telemetryCell(
                            label: "FIRMWARE",
                            value: model.hudDeviceInfo.firmware ?? "—",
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
                .frame(maxWidth: .infinity, minHeight: 90, maxHeight: 150, alignment: .topLeading)
                .padding(7)
                .background(Color.black.opacity(0.32), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(borderSubtle, lineWidth: 1))
            }
            }

            // 4. Compact footer: live connection dot + local App CPU/RAM
            HStack(spacing: 5) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 5, height: 5)
                Text(model.hudDeviceInfo.ownershipLabel)
                    .font(AppFonts.font(size: 8.5, weight: .semibold))
                    .foregroundStyle(model.hudDeviceInfo.status == .offline ? Color(white: 0.60) : statusColor)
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
    var faceplate: FaceplateGeometry = APC64Faceplate()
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
                if let light = lights[id], let control = faceplate.control(for: id) {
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
                        // Unlabelled pads glow solid colour, with no border: borders mark controls to press.
                        ControlOutlineShape(kind: control.shape, scale: scale)
                            .fill(dimmed)
                            .frame(width: rect.width, height: rect.height)
                            .position(x: rect.midX, y: rect.midY)
                    } else {
                        // Buttons get a colour fill light enough to keep the printed label readable.
                        ControlOutlineShape(kind: control.shape, scale: scale)
                            .fill(color.opacity(0.12 + 0.38 * amount))
                            .frame(width: rect.width, height: rect.height)
                            .position(x: rect.midX, y: rect.midY)
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }
}
