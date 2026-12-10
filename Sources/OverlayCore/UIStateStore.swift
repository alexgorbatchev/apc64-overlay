import AppKit
import Foundation

/// A window frame in Cocoa screen coordinates (bottom-left origin), as `NSWindow.frame` reports.
public struct StoredRect: Codable, Equatable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(_ rect: CGRect) {
        x = Double(rect.minX)
        y = Double(rect.minY)
        width = Double(rect.width)
        height = Double(rect.height)
    }

    public var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }

    /// The frame if at least a 60x40-point piece of it is still on one of `screens`
    /// (displays can be unplugged or rearranged between launches).
    public func usable(on screens: [CGRect]) -> CGRect? {
        let frame = rect
        guard frame.width > 0, frame.height > 0 else { return nil }
        let visible = screens.contains { screen in
            let overlap = screen.intersection(frame)
            return !overlap.isNull && overlap.width >= 60 && overlap.height >= 40
        }
        return visible ? frame : nil
    }
}

/// Window layout and viewer state restored on the next launch.
public struct UIState: Codable, Equatable {
    public var hudFrame: StoredRect?
    public var manualFrame: StoredRect?
    public var manualOpen = false
    /// Last viewed page of the open (or last open) guide.
    public var manualPage: Int?
    /// Last viewed page per device, so each device's guide reopens where it was left.
    public var manualPages: [String: Int]?
    /// The device the overlay last showed by user choice.
    public var activeDevice: String?
}

/// Persists `UIState` as JSON under the XDG state directory
/// (`$XDG_STATE_HOME/apc64-overlay/ui-state.json`, default `~/.local/state`).
/// A store without a URL keeps state in memory only (tests, previews).
@MainActor
public final class UIStateStore {
    public let url: URL?
    public private(set) var state: UIState

    public init(url: URL?) {
        self.url = url
        if let url, let data = try? Data(contentsOf: url), let decoded = try? JSONDecoder().decode(UIState.self, from: data) {
            state = decoded
        } else {
            state = UIState()
        }
    }

    public static func memory() -> UIStateStore { UIStateStore(url: nil) }

    /// `$XDG_STATE_HOME` when it is an absolute path (as the spec requires), else `~/.local/state`.
    public nonisolated static func defaultURL(environment: [String: String] = ProcessInfo.processInfo.environment, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        let base: URL
        if let xdg = environment["XDG_STATE_HOME"], xdg.hasPrefix("/") {
            base = URL(fileURLWithPath: xdg, isDirectory: true)
        } else {
            base = home.appendingPathComponent(".local/state", isDirectory: true)
        }
        return base.appendingPathComponent("apc64-overlay/ui-state.json")
    }

    public func update(_ mutate: (inout UIState) -> Void) {
        var next = state
        mutate(&next)
        guard next != state else { return }
        state = next
        save()
    }

    private func save() {
        guard let url else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(state).write(to: url, options: .atomic)
        } catch {
            fputs("apc64-overlay: cannot save UI state to \(url.path): \(error.localizedDescription)\n", stderr)
        }
    }
}

/// Saves a window's frame to the store whenever the user moves or resizes it.
@MainActor
public final class WindowFrameTracker {
    private var observers: [NSObjectProtocol] = []

    public init(window: NSWindow, save: @escaping (CGRect) -> Void) {
        let names: [Notification.Name] = [NSWindow.didMoveNotification, NSWindow.didEndLiveResizeNotification, NSWindow.didResizeNotification]
        observers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak window] _ in
                MainActor.assumeIsolated {
                    guard let window, window.isVisible else { return }
                    save(window.frame)
                }
            }
        }
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }
}
