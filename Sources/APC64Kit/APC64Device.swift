import Foundation
import OverlayCore

/// A decoded message from one of the APC64's USB MIDI ports.
public struct MIDIIncoming {
    public let source: String
    public let isDAWPort: Bool
    public let message: DecodedHardwareMessage

    public init(source: String, isDAWPort: Bool, message: DecodedHardwareMessage) {
        self.source = source
        self.isDAWPort = isDAWPort
        self.message = message
    }
}

/// Frames raw bytes and decodes them as APC64 messages (multi-packet SysEx included).
public final class MIDIStreamParser {
    private let framer = MIDIStreamFramer()

    public init() {}

    public func feed(_ bytes: [UInt8], isDAWPort: Bool) -> [DecodedHardwareMessage] {
        framer.feed(bytes).compactMap { APC64Device.decode($0, isDAWPort: isDAWPort) }
    }
}

/// How the device-neutral core talks to and about an APC64.
public enum APC64Device {
    /// Endpoints whose name contains "APC64"; the `DAW` port (named just "APC64" on some
    /// setups) carries SysEx and DAW-mode traffic.
    public static let portSelection = MIDIPortSelection(
        clientName: "APC64 Proxy",
        belongsToDevice: { $0.localizedCaseInsensitiveContains("APC64") },
        isPrimary: { $0.localizedCaseInsensitiveContains("DAW") || $0.caseInsensitiveCompare("APC64") == .orderedSame }
    )

    /// Decodes one complete MIDI message from a port.
    public static func decode(_ message: [UInt8], isDAWPort: Bool) -> DecodedHardwareMessage? {
        if message.first == 0xF0 {
            return APC64Protocol.decodeSysEx(message)
        }
        return APC64Protocol.decodeChannelMessage(bytes: message, isDAWPort: isDAWPort)
    }

    /// The official APC64 User Guide (v1.1).
    public static let userGuide = ManualSource(
        title: "APC64 User Guide",
        url: URL(string: "https://cdn.inmusicbrands.com/akai/APC64/APC64%20-%20User%20Guide%20-%20v1.1.pdf")!,
        sha256: "db3b7edf52de4d91908c58f35d817d4bcf08b2485ec4515e47ea30ce871de749",
        fileName: "APC64-User-Guide-v1.1.pdf"
    )

    public static let catalog: DeviceCatalog = APC64Catalog()
}

/// The APC64 top panel as device-neutral geometry.
public struct APC64Faceplate: FaceplateGeometry {
    public init() {}
    public var canvasSize: CGSize { FaceplateLayout.canvasSize }
    public var controls: [ControlGeometry] { FaceplateLayout.controls }
    public func control(for id: String) -> ControlGeometry? { FaceplateLayout.control(for: id) }
}

/// APC64 control IDs, hardware labels and palette colours.
public struct APC64Catalog: DeviceCatalog {
    public init() {}

    public func normalize(_ id: String) -> String? {
        ControlID.normalize(id)
    }

    public func displayName(for id: String) -> String? {
        FaceplateLayout.control(for: id)?.displayName
    }

    public func instruction(for id: String) -> String {
        ControlID.instruction(id)
    }

    public func rgb(forColor raw: String) -> [UInt8]? {
        APC64Palette.parseRGBBytes(raw)
    }
}
