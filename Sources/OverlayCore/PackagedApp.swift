import Foundation

/// The `.app` bundle the running executable lives in, found through symlinks.
///
/// `Bundle.main` follows the path the process was started with, so a command linked into
/// `~/.local/bin` sees that folder instead of `PadCoach.app` and loses its Info.plist and
/// resources. This resolves the executable's real path first.
public enum PackagedApp {
    public static let bundle: Bundle? = bundle(containing: Bundle.main.executableURL)

    public static func bundle(containing executable: URL?) -> Bundle? {
        guard let executable else { return nil }
        let app = executable.resolvingSymlinksInPath()
            .deletingLastPathComponent() // MacOS
            .deletingLastPathComponent() // Contents
            .deletingLastPathComponent()
        guard app.pathExtension == "app" else { return nil }
        return Bundle(url: app)
    }
}
