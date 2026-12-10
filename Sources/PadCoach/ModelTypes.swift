import AppKit
import APC64Kit
import Foundation
import OverlayCore
import SwiftUI

/// The controllers the overlay can show, one at a time.
enum ControllerKind: String, CaseIterable, Equatable {
    case apc64
    case launchpad

    var displayName: String {
        switch self {
        case .apc64: return "Akai APC64"
        case .launchpad: return "Novation Launchpad Pro MK3"
        }
    }

    /// Compact name for narrow places such as the event list.
    var shortName: String {
        switch self {
        case .apc64: return "APC64"
        case .launchpad: return "Launchpad Pro"
        }
    }

    static func parse(_ raw: String) -> ControllerKind? {
        switch raw.lowercased() {
        case "apc64", "apc": return .apc64
        case "launchpad", "lp", "launchpad-pro", "lppromk3": return .launchpad
        default: return nil
        }
    }
}

struct Target: Codable, Equatable {
    var id = "none"
    var instruction = "No control selected"
}

enum ProxyOwnership: String, Codable, Equatable {
    case activeDAW = "daw-host"
    case passive = "passive"
    /// Connected, but the APC64's Device Mode is Standalone, so it ignores host control.
    case standalone = "standalone"
    case offline = "offline"

    var badgeLabel: String {
        switch self {
        case .activeDAW: return "DAW HOST"
        case .passive: return "PASSIVE"
        case .standalone: return "STANDALONE"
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
