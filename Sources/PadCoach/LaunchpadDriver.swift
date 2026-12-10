import Combine
import Foundation
import LaunchpadKit
import OverlayCore

/// What a device driver reports into the shared tutoring session.
@MainActor
protocol ControllerSessionHooks: AnyObject {
    func recordEvent(source: String, kind: String, controlId: String?, channel: Int?, note: Int?, controller: Int?, value: Int?, mode: String?, message: String)
    /// A musical note started; returns the calibrated pad it maps to, if any.
    func musicalNoteOn(_ note: UInt8) -> String?
    /// A musical note ended; returns the calibrated pad it maps to, if any.
    func musicalNoteOff(_ note: UInt8) -> String?
    /// A control was pressed or a mode entered; advances an observing guided step.
    func observe(control: String?, modeControl: String?)
    /// Connection or ownership changed (the session may switch the active device).
    func deviceConnectionChanged()
}

/// A light the app set on the Launchpad: a palette entry with a behaviour, or direct RGB.
enum LaunchpadLight: Equatable {
    case palette(color: UInt8, behavior: LaunchpadLightBehavior)
    case rgb([UInt8])
}

/// Drives a Launchpad Pro [MK3]: watches its ports, tracks its layout, routes pad and button
/// input into the session, and lights LEDs. By default it only observes (Live mode keeps
/// playing into the DAW); `claim` enters DAW mode and Programmer mode is explicit.
@MainActor
final class LaunchpadDriver: ObservableObject {
    enum Ownership: String {
        case offline
        case passive
        case daw = "daw-host"
    }

    @Published private(set) var ownership: Ownership = .offline
    @Published private(set) var layout: LaunchpadLayout?
    @Published private(set) var page: UInt8 = 0
    @Published private(set) var firmware: String?
    @Published private(set) var inputPorts: [String] = []
    @Published private(set) var outputPorts: [String] = []
    @Published private(set) var lights: [String: LaunchpadLight] = [:]
    @Published private(set) var heldControls: Set<String> = []

    weak var session: ControllerSessionHooks?
    var transport: MIDITransport?
    private var midi: MIDIObserver?

    var isConnected: Bool { !inputPorts.isEmpty || !outputPorts.isEmpty }
    var isProgrammer: Bool { layout == .programmer }

    init(startServices: Bool) {
        guard startServices else { return }
        let observer = MIDIObserver(
            selection: LaunchpadDevice.portSelection,
            onMessage: { [weak self] source, isPrimary, bytes in
                guard let message = LaunchpadDevice.decode(bytes) else { return }
                Task { @MainActor in self?.ingest(source: source, isDAWPort: isPrimary, message: message) }
            },
            onPortsChanged: { [weak self] sources, destinations in
                Task { @MainActor in self?.updatePorts(sources: sources, destinations: destinations) }
            }
        )
        midi = observer
        transport = observer
        observer.start()
    }

    func stop() {
        release()
        midi?.stop()
    }

    // MARK: Ports and ownership

    func updatePorts(sources: [String], destinations: [String]) {
        let wasConnected = isConnected
        inputPorts = sources
        outputPorts = destinations
        if !isConnected {
            ownership = .offline
            forgetDeviceState()
        } else if !wasConnected {
            ownership = .passive
            sendSetup(LaunchpadProtocol.identityRequest)
            sendSetup(LaunchpadProtocol.layoutRequest)
        }
        session?.deviceConnectionChanged()
    }

    /// Enters DAW mode so Session view and DAW-port buttons belong to the app.
    @discardableResult
    func claim() -> Bool {
        guard isConnected, transport != nil else { return false }
        sendSetup(LaunchpadProtocol.dawMode(true))
        ownership = .daw
        record(kind: "ownership", message: "Entered DAW mode")
        return true
    }

    /// Leaves Programmer and DAW mode, returning the device to standalone Live mode.
    @discardableResult
    func release() -> Bool {
        guard ownership == .daw || isProgrammer else { return false }
        if isProgrammer {
            sendSetup(LaunchpadProtocol.programmerMode(false))
        }
        sendSetup(LaunchpadProtocol.dawMode(false))
        ownership = isConnected ? .passive : .offline
        lights.removeAll()
        heldControls.removeAll()
        record(kind: "ownership", message: "Left DAW mode")
        return true
    }

    private func forgetDeviceState() {
        layout = nil
        page = 0
        lights.removeAll()
        heldControls.removeAll()
    }

    /// Setup SysEx goes to both the MIDI and DAW ports: Novation does not document which
    /// port accepts it, and every setup message is idempotent.
    private func sendSetup(_ bytes: [UInt8]) {
        _ = transport?.sendSysEx(bytes, portHint: LaunchpadDevice.midiPortHint)
        _ = transport?.sendSysEx(bytes, portHint: LaunchpadDevice.dawPortHint)
    }

    // MARK: Input

    func ingest(source: String, isDAWPort: Bool, message: LaunchpadMessage) {
        let port = isDAWPort ? "DAW" : "MIDI"
        switch message {
        case .identity(let version, let bootloader):
            firmware = version
            record(source: port, kind: "identity", message: bootloader ? "Bootloader \(version)" : "Identity FW \(version)")

        case .layout(let newLayout, let newPage):
            let changed = newLayout != layout
            layout = newLayout
            page = newPage
            if changed {
                heldControls.removeAll()
            }
            record(source: port, kind: "mode", controlId: newLayout.modeButton, value: Int(newLayout.rawValue), mode: newLayout.cliName, message: "LAYOUT → \(newLayout.cliName.uppercased())")
            session?.observe(control: nil, modeControl: newLayout.modeButton)
            if newLayout == .programmer || newLayout == .session {
                repaintLights()
            }

        case .noteOn(let channel, let note, let velocity):
            if let pad = positionalControl(note: note, isDAWPort: isDAWPort) {
                press(pad, value: Int(velocity), port: port)
            } else {
                let pad = session?.musicalNoteOn(note)
                record(source: port, kind: "note-on", controlId: pad, channel: Int(channel), note: Int(note), value: Int(velocity), message: "Note On \(MIDINote.name(note)) (\(note)) ch\(channel) v\(velocity)")
                if let pad { session?.observe(control: pad, modeControl: nil) }
            }

        case .noteOff(let channel, let note):
            if let pad = positionalControl(note: note, isDAWPort: isDAWPort) {
                releaseControl(pad, port: port)
            } else {
                let pad = session?.musicalNoteOff(note)
                record(source: port, kind: "note-off", controlId: pad, channel: Int(channel), note: Int(note), message: "Note Off \(MIDINote.name(note)) (\(note)) ch\(channel)")
            }

        case .controlChange(let channel, let controller, let value):
            // Buttons send CCs on the DAW port in DAW mode and on the MIDI port in Programmer
            // mode. Release values are undocumented; zero is treated as release.
            if (isDAWPort || isProgrammer), let id = LaunchpadControls.controlID(forIndex: controller), !LaunchpadControls.isPad(id) {
                if value > 0 { press(id, value: Int(value), port: port) } else { releaseControl(id, port: port) }
            } else {
                record(source: port, kind: "cc", channel: Int(channel), controller: Int(controller), value: Int(value), message: "CC \(controller)=\(value) ch\(channel)")
            }

        case .polyAftertouch(let channel, let note, let pressure):
            record(source: port, kind: "aftertouch", channel: Int(channel), note: Int(note), value: Int(pressure), message: "AT \(MIDINote.name(note)) ch\(channel) p\(pressure)")

        case .channelPressure(let channel, let pressure):
            record(source: port, kind: "pressure", channel: Int(channel), value: Int(pressure), message: "Pressure ch\(channel) p\(pressure)")

        case .sysEx(let bytes):
            record(source: port, kind: "sysex", message: "SysEx \(bytes.count) bytes")
        }
    }

    /// Pads report positions on the MIDI port in Programmer mode and on the DAW port in
    /// Session view; everywhere else their notes are musical.
    private func positionalControl(note: UInt8, isDAWPort: Bool) -> String? {
        let positional = (isProgrammer && !isDAWPort) || (isDAWPort && layout == .session)
        guard positional, let id = LaunchpadControls.controlID(forIndex: note), LaunchpadControls.isPad(id) else { return nil }
        return id
    }

    private func press(_ id: String, value: Int, port: String) {
        heldControls.insert(id)
        let label = LaunchpadControls.displayName(for: id) ?? id.uppercased()
        record(source: port, kind: "press", controlId: id, value: value, message: "\(label) pressed")
        session?.observe(control: id, modeControl: nil)
    }

    private func releaseControl(_ id: String, port: String) {
        heldControls.remove(id)
        let label = LaunchpadControls.displayName(for: id) ?? id.uppercased()
        record(source: port, kind: "release", controlId: id, value: 0, message: "\(label) released")
    }

    private func record(source: String = "Proxy", kind: String, controlId: String? = nil, channel: Int? = nil, note: Int? = nil, controller: Int? = nil, value: Int? = nil, mode: String? = nil, message: String) {
        session?.recordEvent(source: source, kind: kind, controlId: controlId, channel: channel, note: note, controller: controller, value: value, mode: mode, message: message)
    }

    // MARK: Commands

    func handle(_ command: LaunchpadCommand) -> Response {
        switch command {
        case .claim:
            return claim() ? .ok : .error("no Launchpad Pro MK3 connected")
        case .release:
            return release() ? .ok : .error("the Launchpad is not in DAW or Programmer mode")
        case .identity:
            guard isConnected else { return .error("no Launchpad Pro MK3 connected") }
            sendSetup(LaunchpadProtocol.identityRequest)
            return .ok
        case .mode(let request):
            return requestMode(request)
        case .led(let id, let color, let behavior):
            return light(id, .palette(color: color, behavior: behavior))
        case .rgb(let id, let rgb):
            guard isProgrammer else { return .error("rgb lighting needs Programmer mode (`mode programmer`)") }
            return light(id, .rgb(rgb))
        case .ledClear:
            guard let transport else { return .error("no Launchpad Pro MK3 connected") }
            for id in lights.keys {
                guard let index = LaunchpadControls.index(for: id) else { continue }
                _ = transport.sendChannelMIDI(LaunchpadProtocol.paletteLight(index: index, isPad: LaunchpadControls.isPad(id), color: 0, behavior: .steady), portHint: lightPort)
            }
            lights.removeAll()
            return .ok
        case .rawMIDI(let bytes, let portHint):
            guard let transport, transport.sendChannelMIDI(bytes, portHint: portHint ?? LaunchpadDevice.midiPortHint) else {
                return .error("no Launchpad Pro MK3 connected")
            }
            return .ok
        case .rawSysEx(let bytes):
            guard isConnected else { return .error("no Launchpad Pro MK3 connected") }
            sendSetup(bytes)
            return .ok
        }
    }

    private func requestMode(_ request: LaunchpadModeRequest) -> Response {
        guard isConnected else { return .error("no Launchpad Pro MK3 connected") }
        switch request {
        case .programmer:
            sendSetup(LaunchpadProtocol.programmerMode(true))
            adoptRequestedLayout(.programmer)
        case .live:
            sendSetup(LaunchpadProtocol.programmerMode(false))
            if layout == .programmer { layout = nil }
            sendSetup(LaunchpadProtocol.layoutRequest)
        case .layout(let target):
            if target == .session, ownership != .daw {
                return .error("Session view needs DAW mode; run `claim` first")
            }
            if target == .programmer {
                sendSetup(LaunchpadProtocol.programmerMode(true))
            } else {
                sendSetup(LaunchpadProtocol.selectLayout(target))
            }
            adoptRequestedLayout(target)
        }
        return .ok
    }

    /// The device reports layout changes, but a report may not follow a request, so the
    /// requested layout is assumed until one arrives.
    private func adoptRequestedLayout(_ target: LaunchpadLayout) {
        layout = target
        page = 0
        heldControls.removeAll()
        record(kind: "mode", controlId: target.modeButton, value: Int(target.rawValue), mode: target.cliName, message: "LAYOUT → \(target.cliName.uppercased())")
        repaintLights()
    }

    /// Programmer-mode lighting goes to the MIDI port; Session lighting to the DAW port.
    private var lightPort: String {
        isProgrammer ? LaunchpadDevice.midiPortHint : LaunchpadDevice.dawPortHint
    }

    private func light(_ id: String, _ value: LaunchpadLight) -> Response {
        guard isProgrammer || ownership == .daw else {
            return .error("lighting needs DAW mode (`claim`) or Programmer mode (`mode programmer`)")
        }
        guard let transport, let index = LaunchpadControls.index(for: id) else { return .error("no Launchpad Pro MK3 connected") }
        let sent: Bool
        switch value {
        case .palette(let color, let behavior):
            sent = transport.sendChannelMIDI(LaunchpadProtocol.paletteLight(index: index, isPad: LaunchpadControls.isPad(id), color: color, behavior: behavior), portHint: lightPort)
            if sent {
                if color == 0 { lights[id] = nil } else { lights[id] = value }
            }
        case .rgb(let rgb):
            sent = transport.sendSysEx(LaunchpadProtocol.rgbLights([(index: index, rgb: rgb)]), portHint: LaunchpadDevice.midiPortHint)
            if sent { lights[id] = rgb.allSatisfy { $0 == 0 } ? nil : value }
        }
        return sent ? .ok : .error("no Launchpad Pro MK3 connected")
    }

    private func repaintLights() {
        guard let transport, isProgrammer || (ownership == .daw && layout == .session) else { return }
        for (id, value) in lights.sorted(by: { $0.key < $1.key }) {
            guard let index = LaunchpadControls.index(for: id) else { continue }
            switch value {
            case .palette(let color, let behavior):
                _ = transport.sendChannelMIDI(LaunchpadProtocol.paletteLight(index: index, isPad: LaunchpadControls.isPad(id), color: color, behavior: behavior), portHint: lightPort)
            case .rgb(let rgb) where isProgrammer:
                _ = transport.sendSysEx(LaunchpadProtocol.rgbLights([(index: index, rgb: rgb)]), portHint: LaunchpadDevice.midiPortHint)
            case .rgb:
                break
            }
        }
    }

    // MARK: Mirror and state

    /// Lights the device certainly shows: every app light in Programmer mode, palette lights
    /// in host-drawn Session view (DAW mode). Other layouts are drawn by the device itself.
    var deviceLights: [String: DeviceLight] {
        let sessionView = ownership == .daw && layout == .session
        guard isProgrammer || sessionView else { return [:] }
        var result: [String: DeviceLight] = [:]
        for (id, value) in lights {
            switch value {
            case .palette(let color, let behavior):
                result[id] = DeviceLight(rgb: LaunchpadPalette.rgb(for: color), behavior: Self.mirrorBehavior(behavior), source: .host)
            case .rgb(let rgb) where isProgrammer:
                result[id] = DeviceLight(rgb: rgb, behavior: 6, source: .host)
            case .rgb:
                break
            }
        }
        return result
    }

    /// HUD animation codes: steady at full brightness, flashing once per beat and pulsing
    /// over two beats (120 BPM without MIDI clock), per the Programmer's Reference.
    static func mirrorBehavior(_ behavior: LaunchpadLightBehavior) -> UInt8 {
        switch behavior {
        case .steady: return 6
        case .flash: return 14
        case .pulse: return 10
        }
    }

    func stateJSON() -> [String: Any] {
        var obj: [String: Any] = [
            "connected": isConnected,
            "ownership": isProgrammer ? "programmer" : ownership.rawValue,
            "currentMode": layout?.cliName ?? "unknown",
            "page": Int(page),
            "inputPorts": inputPorts,
            "outputPorts": outputPorts,
        ]
        if let firmware { obj["firmware"] = firmware }
        return obj
    }
}
