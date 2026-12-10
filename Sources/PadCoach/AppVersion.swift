import Foundation
import OverlayCore

/// The release version, read from the packaged app's Info.plist (`just bundle <version>`).
/// Builds run straight from SwiftPM have no Info.plist and report `dev`.
enum AppVersion {
    static var current: String {
        version(from: PackagedApp.bundle?.infoDictionary)
    }

    static func version(from info: [String: Any]?) -> String {
        guard let version = info?["CFBundleShortVersionString"] as? String, !version.isEmpty else { return "dev" }
        return version
    }
}
