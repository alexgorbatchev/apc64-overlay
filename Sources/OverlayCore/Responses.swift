import Foundation

public struct CmdError: Error, LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public enum Response {
    case ok
    case json(Any)
    /// Raw text for agents (e.g. manual pages), cheaper to read than JSON-escaped strings.
    case plain(String)
    case error(String)

    public func text() -> String {
        switch self {
        case .ok:
            return "ok"
        case .plain(let text):
            return text
        case .error(let m):
            return "error: \(m)"
        case .json(let value):
            guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]),
                  let str = String(data: data, encoding: .utf8) else {
                return "{}"
            }
            return str
        }
    }
}

