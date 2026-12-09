import Foundation
import OverlayCore

/// How the device-neutral core talks to and about a Launchpad Pro [MK3].
public enum LaunchpadDevice {
    /// Endpoints named for the Launchpad Pro [MK3] ("LPProMK3 MIDI", "LPProMK3 DAW",
    /// "LPProMK3 DIN"; macOS may prefix "Launchpad Pro MK3"). The DAW port is primary: DAW
    /// mode, Session lighting and DAW-port button presses use it. Programmer-mode lighting and
    /// pad playing use the MIDI port.
    public static let portSelection = MIDIPortSelection(
        clientName: "Launchpad Pro Proxy",
        belongsToDevice: { name in
            name.localizedCaseInsensitiveContains("LPProMK3") || name.localizedCaseInsensitiveContains("Launchpad Pro MK3")
        },
        isPrimary: { $0.localizedCaseInsensitiveContains("DAW") }
    )

    /// Port hint for the MIDI port (notes, Programmer-mode events and lighting).
    public static let midiPortHint = "LPProMK3 MIDI"
    /// Port hint for the DAW port.
    public static let dawPortHint = "LPProMK3 DAW"

    public static func decode(_ message: [UInt8]) -> LaunchpadMessage? {
        LaunchpadProtocol.decode(message)
    }

    /// The official Launchpad Pro [MK3] User Guide.
    public static let userGuide = ManualSource(
        title: "Launchpad Pro [MK3] User Guide",
        url: URL(string: "https://fael-downloads-prod.focusrite.com/customer/prod/s3fs-public/downloads/Launchpad%20Pro%20User%20Guide.pdf")!,
        sha256: "0c7e6ac108fe53ba62fa9e08515d0aeea12b5901b518d3689f9aa33967998c38",
        fileName: "Launchpad-Pro-MK3-User-Guide.pdf"
    )

    public static let catalog: DeviceCatalog = LaunchpadCatalog()
    public static let faceplate: FaceplateGeometry = LaunchpadFaceplate.shared
}

/// Launchpad control IDs, hardware labels and palette colours.
public struct LaunchpadCatalog: DeviceCatalog {
    public init() {}

    public func normalize(_ id: String) -> String? {
        LaunchpadControls.normalize(id)
    }

    public func displayName(for id: String) -> String? {
        LaunchpadControls.displayName(for: id)
    }

    public func instruction(for id: String) -> String {
        guard let normalized = normalize(id), normalized != "none" else { return "No control selected" }
        if normalized.hasPrefix("pad:") { return "Press the highlighted pad" }
        return "Press \(displayName(for: normalized) ?? normalized.uppercased())"
    }

    public func rgb(forColor raw: String) -> [UInt8]? {
        LaunchpadPalette.parseRGBBytes(raw)
    }
}
