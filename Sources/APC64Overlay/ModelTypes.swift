import AppKit
import APC64Kit
import Foundation
import OverlayCore
import SwiftUI

struct Target: Codable, Equatable {
    var id = "none"
    var instruction = "No control selected"
}

enum ProxyOwnership: String, Codable, Equatable {
    case activeDAW = "daw-host"
    case passive = "passive"
    case offline = "offline"

    var badgeLabel: String {
        switch self {
        case .activeDAW: return "DAW HOST"
        case .passive: return "PASSIVE"
        case .offline: return "OFFLINE"
        }
    }
}

struct APC64Event: Codable, Identifiable, Equatable {
    let seq: Int
    let time: Date
    let source: String
    let kind: String
    let controlId: String?
    let channel: Int?
    let note: Int?
    let controller: Int?
    let value: Int?
    let mode: String?
    let message: String

    var id: Int { seq }

    func jsonObject() -> [String: Any] {
        var obj: [String: Any] = [
            "seq": seq,
            "timestamp": ISO8601DateFormatter().string(from: time),
            "source": source,
            "kind": kind,
            "message": message,
        ]
        if let controlId { obj["controlId"] = controlId }
        if let channel { obj["channel"] = channel }
        if let note { obj["note"] = note }
        if let controller { obj["controller"] = controller }
        if let value { obj["value"] = value }
        if let mode { obj["mode"] = mode }
        return obj
    }
}
