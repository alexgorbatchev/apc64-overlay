import AppKit
import SwiftUI

struct Target: Codable, Equatable { var id = "none"; var instruction = "No control selected" }
struct Activity: Codable, Identifiable, Equatable { let id: UUID; let time: Date; let source: String; let message: String }
struct Status: Codable { let target: Target; let feedback: String; let sourceCount: Int; let connectionCount: Int; let recentActivity: [Activity] }

enum ControlID {
    static let modes = ["session", "note", "chord", "step-seq", "project", "custom"]
    static let transports = ["play", "stop", "record"]
    static let tracks = (1...8).map { "track:\($0)" }
    static let outer = ["device", "volume", "pan", "send", "channel-strip", "off", "tempo", "clear", "duplicate", "fixed-length", "quantize", "undo", "shift", "track-record", "track-mute", "track-solo", "track-stop", "left", "right", "up", "down", "encoder", "oled"]
    static func pad(_ id: String) -> Bool { let p = id.dropFirst(4).split(separator: ","); return id.hasPrefix("pad:") && p.count == 2 && p.allSatisfy { (1...8).contains(Int($0) ?? 0) } }
    static func numbered(_ id: String, prefix: String, range: ClosedRange<Int>) -> Bool { guard id.hasPrefix(prefix), let value = Int(id.dropFirst(prefix.count)) else { return false }; return range.contains(value) }
    static func valid(_ id: String) -> Bool { id == "none" || modes.contains(id) || transports.contains(id) || tracks.contains(id) || numbered(id, prefix: "track-control:", range: 1...8) || outer.contains(id) || numbered(id, prefix: "strip:left:", range: 1...4) || numbered(id, prefix: "strip:right:", range: 1...4) || numbered(id, prefix: "scene:", range: 1...8) || pad(id) }
    static func instruction(_ id: String) -> String { id == "none" ? "No control selected" : id.hasPrefix("pad:") ? "Press the highlighted pad" : "Press the highlighted \(id.replacingOccurrences(of: "-", with: " ")) button" }
}

enum Command { case highlight(String, String?), clear, target, status, activity, feedback(String)
    static func parse(_ line: String) -> Result<Command, Error> { let p = line.split(separator: " ", maxSplits: 2).map(String.init); guard let name = p.first else { return .failure(CmdError("empty command")) }; switch name { case "highlight": guard p.count > 1 else { return .failure(CmdError("usage: highlight <control-id> [instruction]")) }; return .success(.highlight(p[1], p.count > 2 ? p[2] : nil)); case "clear": return .success(.clear); case "target": return .success(.target); case "status": return .success(.status); case "activity": return .success(.activity); case "feedback": guard p.count == 2, ["done", "need-help"].contains(p[1]) else { return .failure(CmdError("usage: feedback <done|need-help>")) }; return .success(.feedback(p[1])); default: return .failure(CmdError("unknown command: \(name)")) } }
}
struct CmdError: Error, LocalizedError { let message: String; init(_ message: String) { self.message = message }; var errorDescription: String? { message } }
enum Response { case ok, json(Any), error(String); func text() -> String { switch self { case .ok: return "ok"; case .error(let m): return "error: \(m)"; case .json(let value): return (try? String(data: JSONSerialization.data(withJSONObject: value), encoding: .utf8)) ?? "{}" } } }

@MainActor final class OverlayModel: ObservableObject {
    @Published private(set) var target = Target(); @Published private(set) var feedback = "Waiting for your response"; @Published private(set) var activities: [Activity] = []; @Published private(set) var sourceCount = 0; @Published private(set) var connectionCount = 0
    let runtimeDirectory: URL; private var server: SocketServer?; private var midi: MIDIObserver?
    init(startServices: Bool = true) {
        runtimeDirectory = RuntimePaths.directory()
        guard startServices else { return }
        midi = MIDIObserver { [weak self] event in Task { @MainActor in self?.record(event) } } onSourcesChanged: { [weak self] count in Task { @MainActor in self?.sourceCount = count; self?.connectionCount = count } }
        midi?.start()
        server = SocketServer(path: runtimeDirectory.appendingPathComponent("control.sock")) { [weak self] line in await MainActor.run { self?.handle(line) ?? .error("overlay unavailable") } }
        server?.start()
    }
    var socketPath: String { runtimeDirectory.appendingPathComponent("control.sock").path }
    func handle(_ line: String) -> Response { switch Command.parse(line) { case .failure(let error): return .error(error.localizedDescription); case .success(let command): switch command { case .highlight(let id, let instruction): guard ControlID.valid(id) else { return .error("unknown control ID: \(id)") }; target = Target(id: id, instruction: instruction ?? ControlID.instruction(id)); feedback = "Waiting for your response"; return .ok; case .clear: target = Target(); return .ok; case .target: return .json(["id": target.id, "instruction": target.instruction]); case .status: return .json(["target": ["id": target.id, "instruction": target.instruction], "feedback": feedback, "sourceCount": sourceCount, "connectionCount": connectionCount, "recentActivity": activities.map { ["source": $0.source, "message": $0.message] }]); case .activity: return .json(activities.map { ["source": $0.source, "message": $0.message] }); case .feedback(let value): feedback = value; return .ok } } }
    func record(_ event: MIDIEvent) { activities.insert(Activity(id: UUID(), time: Date(), source: event.source, message: event.message), at: 0); activities = Array(activities.prefix(8)) }
    func updateSourceCount(_ count: Int) { sourceCount = count; connectionCount = count }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    func applicationDidFinishLaunching(_ notification: Notification) {
        let model = OverlayModel()
        let resources = AppResourceMonitor()
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 926, height: 544),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "APC64 Overlay"
        window.level = .floating
        window.isMovableByWindowBackground = true
        window.minSize = NSSize(width: 786, height: 452)
        window.contentView = NSHostingView(rootView: FaceplateView(model: model, resources: resources))
        if let frame = NSScreen.main?.visibleFrame {
            let width: CGFloat = 926
            let height: CGFloat = 544
            window.setFrame(NSRect(x: frame.maxX - width - 20, y: frame.maxY - height - 20, width: width, height: height), display: true)
        }
        window.orderFrontRegardless()
    }
}
if CommandLine.arguments.count > 1 { CLI.run(Array(CommandLine.arguments.dropFirst())) } else { let app = NSApplication.shared; let delegate = AppDelegate(); app.delegate = delegate; app.run() }

struct CLI { static func run(_ arguments: [String]) { guard !arguments.isEmpty else { print("usage: apc64-overlay <highlight|clear|target|status|activity|feedback> ..."); exit(2) }; let path = RuntimePaths.directory().appendingPathComponent("control.sock").path; guard FileManager.default.fileExists(atPath: path) else { fputs("error: overlay is not running\n", stderr); exit(2) }; let fd = socket(AF_UNIX, SOCK_STREAM, 0); var address = sockaddr_un(); address.sun_family = sa_family_t(AF_UNIX); path.withCString { p in withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: UnsafeRawBufferPointer(start: p, count: min(path.utf8.count + 1, $0.count))) } }; let result = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }; guard result == 0 else { fputs("error: cannot connect to overlay\n", stderr); exit(2) }; (arguments.joined(separator: " ") + "\n").withCString { _ = write(fd, $0, strlen($0)) }; var buffer = [UInt8](repeating: 0, count: 4096); let count = read(fd, &buffer, buffer.count); close(fd); let response = String(decoding: buffer[..<max(count, 0)], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines); print(response); if response.hasPrefix("error:") { exit(2) } } }
