import CoreMIDI
import Foundation

struct MIDIEvent { let source: String; let message: String }

final class MIDIObserver {
    private static var sink: ((MIDIEvent) -> Void)?
    private static var currentSource = "APC64 endpoint"
    private let onEvent: (MIDIEvent) -> Void
    private let onSourcesChanged: (Int) -> Void
    private var client = MIDIClientRef()
    private var ports: [MIDIEndpointRef: MIDIPortRef] = [:]
    private var timer: DispatchSourceTimer?

    init(onEvent: @escaping (MIDIEvent) -> Void, onSourcesChanged: @escaping (Int) -> Void) { self.onEvent = onEvent; self.onSourcesChanged = onSourcesChanged }

    func start() {
        MIDIObserver.sink = onEvent
        MIDIClientCreate("APC64 Overlay" as CFString, nil, nil, &client)
        refresh()
        let timer = DispatchSource.makeTimerSource()
        timer.schedule(deadline: .now() + 3, repeating: 3)
        timer.setEventHandler { [weak self] in self?.refresh() }
        timer.resume()
        self.timer = timer
    }

    private func refresh() {
        var active = Set<MIDIEndpointRef>()
        for index in 0..<MIDIGetNumberOfSources() {
            let source = MIDIGetSource(index)
            let label = displayName(of: source)
            guard label.localizedCaseInsensitiveContains("APC64") else { continue }
            active.insert(source)
            if ports[source] == nil { connect(source: source, label: label) }
        }
        for endpoint in ports.keys where !active.contains(endpoint) { if let port = ports.removeValue(forKey: endpoint) { MIDIPortDispose(port) } }
        onSourcesChanged(ports.count)
    }

    private func displayName(of endpoint: MIDIEndpointRef) -> String {
        var value: Unmanaged<CFString>?
        if MIDIObjectGetStringProperty(endpoint, kMIDIPropertyDisplayName, &value) == noErr, let value { return value.takeRetainedValue() as String }
        return "APC64 source"
    }

    private func connect(source: MIDIEndpointRef, label: String) {
        var port = MIDIPortRef()
        let context = Unmanaged.passRetained(EventContext(label: label, callback: onEvent)).toOpaque()
        let status = MIDIInputPortCreateWithProtocol(client, "APC64 \(label)" as CFString, ._1_0, &port) { list, _ in
            MIDIObserver.currentSource = label
            MIDIEventListForEachEvent(list, { _, _, message in
                let value = message
                guard value.type.rawValue == 0x2 else { return }
                let voice = value.channelVoice1
                let channel = voice.channel + 1
                let event: MIDIEvent?
                switch voice.status.rawValue {
                case 0x8: event = MIDIEvent(source: MIDIObserver.currentSource, message: "Note Off ch \(channel) note \(voice.note.number) vel \(voice.note.velocity)")
                case 0x9: event = MIDIEvent(source: MIDIObserver.currentSource, message: voice.note.velocity == 0 ? "Note Off ch \(channel) note \(voice.note.number)" : "Note On ch \(channel) note \(voice.note.number) vel \(voice.note.velocity)")
                case 0xB: event = MIDIEvent(source: MIDIObserver.currentSource, message: "CC ch \(channel) \(voice.controlChange.index)=\(voice.controlChange.data)")
                default: event = MIDIEvent(source: MIDIObserver.currentSource, message: String(format: "MIDI status 0x%X ch %d", voice.status.rawValue, channel))
                }
                if let event { MIDIObserver.sink?(event) }
            }, nil)
        }
        if status == noErr, MIDIPortConnectSource(port, source, nil) == noErr { ports[source] = port } else { Unmanaged<EventContext>.fromOpaque(context).release(); MIDIPortDispose(port) }
    }

}

private final class EventContext { let label: String; let callback: (MIDIEvent) -> Void; init(label: String, callback: @escaping (MIDIEvent) -> Void) { self.label = label; self.callback = callback } }
