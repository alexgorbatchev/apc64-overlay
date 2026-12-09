import SwiftUI

/// Original schematic coordinates derived from the private manual page-5 reference.
enum FaceplateLayout {
    static let size = CGSize(width: 570, height: 412)
    static let padOrigin = CGPoint(x: 156, y: 64)
    static let padStep: CGFloat = 36.8
    static func pad(_ row: Int, _ column: Int) -> CGPoint { CGPoint(x: padOrigin.x + padStep * CGFloat(column), y: padOrigin.y + padStep * CGFloat(row)) }
}

struct FaceplateView: View {
    @ObservedObject var model: OverlayModel
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { Text("APC64 OVERLAY").font(.system(size: 13, weight: .black, design: .rounded)); Spacer(); Text("PASSIVE · \(model.connectionCount) SRC").font(.caption2).foregroundStyle(.green); Button("×") { NSApp.terminate(nil) }.buttonStyle(.plain) }
            HStack(alignment: .top, spacing: 10) {
                schematic
                VStack(alignment: .leading, spacing: 6) {
                    Text("NEXT CONTROL").font(.caption2).foregroundStyle(.secondary)
                    Text(model.target.instruction).font(.headline).foregroundStyle(model.target.id == "none" ? .white : .orange).lineLimit(3).minimumScaleFactor(0.72).fixedSize(horizontal: false, vertical: true).frame(minHeight: 48, alignment: .topLeading)
                    Divider()
                    Text("LIVE FEEDBACK").font(.caption2).foregroundStyle(.secondary)
                    Text(model.feedback)
                    Text(model.activities.first.map { "\($0.source): \($0.message)" } ?? "No MIDI events observed yet").font(.caption).foregroundStyle(.secondary).lineLimit(3)
                    Text("\(model.sourceCount) APC64 source(s) connected").font(.caption2).foregroundStyle(.secondary)
                    HStack { Button("Done") { _ = model.handle("feedback done") }; Button("Need help") { _ = model.handle("feedback need-help") } }.buttonStyle(.borderedProminent)
                }.frame(width: 190, alignment: .leading)
            }
        }.padding(12).background(.black.opacity(0.94)).foregroundStyle(.white)
    }

    private var schematic: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12).fill(Color(red: 0.08, green: 0.09, blue: 0.1)).overlay(RoundedRectangle(cornerRadius: 12).stroke(.gray.opacity(0.45)))
            ForEach(0..<4, id: \.self) { index in
                let row = index < 2 ? 116 : 270
                let column = index % 2 == 0 ? 26 : 74
                let rightColumn = index % 2 == 0 ? 495 : 542
                AnchoredCell(id: "strip:left:\(index + 1)", label: "", center: CGPoint(x: column, y: row), size: CGSize(width: 25, height: 124), model: model, fill: Color(red: 0.14, green: 0.16, blue: 0.18))
                AnchoredCell(id: "strip:right:\(index + 1)", label: "", center: CGPoint(x: rightColumn, y: row), size: CGSize(width: 25, height: 124), model: model, fill: Color(red: 0.14, green: 0.16, blue: 0.18))
            }
            let modeLabels = ["SESSION", "NOTE", "CHORD", "STEP SEQ", "PROJECT", "CUSTOM"]
            ForEach(0..<6, id: \.self) { i in AnchoredCell(id: ControlID.modes[i], label: modeLabels[i], center: CGPoint(x: 151 + 31 * i, y: 27), size: CGSize(width: 29, height: 22), model: model) }
            ForEach(Array(zip(["play", "stop", "record"], ["PLAY", "STOP", "REC"])), id: \.0) { item in AnchoredCell(id: item.0, label: item.1, center: CGPoint(x: item.0 == "play" ? 355 : item.0 == "stop" ? 386 : 416, y: 27), size: CGSize(width: 28, height: 22), model: model) }
            ForEach(0..<8, id: \.self) { i in AnchoredCell(id: "scene:\(i + 1)", label: "S\(i + 1)", center: CGPoint(x: 453, y: 64 + 36.8 * CGFloat(i)), size: CGSize(width: 25, height: 20), model: model) }
            ForEach(0..<8, id: \.self) { row in ForEach(0..<8, id: \.self) { column in AnchoredCell(id: "pad:\(row + 1),\(column + 1)", label: "", center: FaceplateLayout.pad(row, column), size: CGSize(width: 31, height: 31), model: model, fill: Color(red: 0.26, green: 0.27, blue: 0.27)) } }
            ForEach(0..<8, id: \.self) { i in AnchoredCell(id: "track:\(i + 1)", label: "\(i + 1)", center: CGPoint(x: 156 + 36.8 * CGFloat(i), y: 358), size: CGSize(width: 30, height: 18), model: model) ; AnchoredCell(id: "track-control:\(i + 1)", label: "\(i + 1)", center: CGPoint(x: 156 + 36.8 * CGFloat(i), y: 386), size: CGSize(width: 30, height: 16), model: model) }
            let stripModes = ["DEVICE", "VOLUME", "PAN", "SEND", "CHANNEL STRIP", "OFF"]
            ForEach(0..<6, id: \.self) { i in AnchoredCell(id: stripModes[i].lowercased().replacingOccurrences(of: " ", with: "-"), label: stripModes[i], center: CGPoint(x: 117, y: 55 + 18.5 * CGFloat(i)), size: CGSize(width: 42, height: 16), model: model) }
            let actions = ["tempo", "clear", "duplicate", "fixed-length", "quantize", "undo", "shift"]
            ForEach(0..<7, id: \.self) { i in AnchoredCell(id: actions[i], label: actions[i].uppercased(), center: CGPoint(x: 117, y: [174, 200, 222, 244, 263, 287, 309][i]), size: CGSize(width: 42, height: 17), model: model) }
            ForEach(Array(zip(["track-record", "track-mute", "track-solo", "track-stop"], ["REC", "MUTE", "SOLO", "STOP"])), id: \.0) { item in AnchoredCell(id: item.0, label: item.1, center: CGPoint(x: 117, y: [335, 353, 372, 390][["track-record", "track-mute", "track-solo", "track-stop"].firstIndex(of: item.0)!]), size: CGSize(width: 42, height: 16), model: model) }
            ForEach(Array(zip(["left", "up", "down", "right"], [CGPoint(x: 20, y: 375), CGPoint(x: 49, y: 365), CGPoint(x: 49, y: 388), CGPoint(x: 76, y: 375)])), id: \.0) { item in AnchoredCell(id: item.0, label: item.0 == "left" ? "◀" : item.0 == "right" ? "▶" : item.0 == "up" ? "▲" : "▼", center: item.1, size: CGSize(width: 22, height: 20), model: model) }
            AnchoredCell(id: "oled", label: "OLED", center: CGPoint(x: 473, y: 372), size: CGSize(width: 64, height: 28), model: model)
            AnchoredCell(id: "encoder", label: "ENC", center: CGPoint(x: 529, y: 375), size: CGSize(width: 28, height: 28), model: model)
        }.frame(width: FaceplateLayout.size.width, height: FaceplateLayout.size.height)
    }
}

struct AnchoredCell: View {
    let id: String; let label: String; let center: CGPoint; let size: CGSize; @ObservedObject var model: OverlayModel; var fill: Color = Color(red: 0.14, green: 0.16, blue: 0.18)
    var selected: Bool { model.target.id == id }
    var pointerIsAbove: Bool { center.y <= 30 }
    var body: some View { ZStack { RoundedRectangle(cornerRadius: 3).fill(fill).overlay(RoundedRectangle(cornerRadius: 3).stroke(selected ? .yellow : .gray.opacity(0.55), lineWidth: selected ? 2 : 1)); Text(label).font(.system(size: label.count > 8 ? 5 : 7, weight: .bold)).lineLimit(label == "STEP SEQ" || label == "CHANNEL STRIP" ? 2 : 1).minimumScaleFactor(0.55).multilineTextAlignment(.center).foregroundStyle(.white); if selected { Text(pointerIsAbove ? "↓" : "←").font(.system(size: 12, weight: .black)).foregroundStyle(.black).frame(width: 18, height: 18).background(Color.yellow).clipShape(RoundedRectangle(cornerRadius: 3)).offset(x: pointerIsAbove ? 0 : size.width / 2 + 14, y: pointerIsAbove ? -(size.height / 2 + 13) : 0) } }.frame(width: size.width, height: size.height).position(center).zIndex(selected ? 10 : 0) }
}
