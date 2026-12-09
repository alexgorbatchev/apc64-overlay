import CoreMIDI
import Foundation

struct MIDIIncoming {
    let source: String
    let isDAWPort: Bool
    let message: DecodedHardwareMessage
}

/// Parses raw MIDI 1.0 byte streams (including multi-packet SysEx) into decoded APC64 messages.
final class MIDIStreamParser {
    private var inSysEx = false
    private var sysExBuffer: [UInt8] = []
    private var runningStatus: UInt8 = 0
    private var channelBuffer: [UInt8] = []
    private var expectedChannelLength = 0

    func feed(_ bytes: [UInt8], isDAWPort: Bool) -> [DecodedHardwareMessage] {
        var decoded: [DecodedHardwareMessage] = []
        for byte in bytes {
            // System Real-Time messages (0xF8..0xFF) can be interleaved anywhere without changing state
            if byte >= 0xF8 {
                continue
            }

            if byte == 0xF0 {
                inSysEx = true
                sysExBuffer = [0xF0]
                runningStatus = 0
                channelBuffer.removeAll(keepingCapacity: true)
                expectedChannelLength = 0
                continue
            }

            if byte == 0xF7 {
                if inSysEx {
                    sysExBuffer.append(0xF7)
                    decoded.append(APC64Protocol.decodeSysEx(sysExBuffer))
                    sysExBuffer.removeAll(keepingCapacity: true)
                    inSysEx = false
                }
                continue
            }

            if inSysEx {
                if byte >= 0x80 {
                    // Interrupted SysEx by another status byte
                    inSysEx = false
                    sysExBuffer.removeAll(keepingCapacity: true)
                } else {
                    sysExBuffer.append(byte)
                    continue
                }
            }

            if byte >= 0x80 {
                if byte >= 0xF0 {
                    // System Common resets running status
                    runningStatus = 0
                    channelBuffer.removeAll(keepingCapacity: true)
                    expectedChannelLength = 0
                    continue
                }
                runningStatus = byte
                channelBuffer = [byte]
                expectedChannelLength = Self.expectedLength(for: byte)
                continue
            }

            // Data byte (0x00..0x7F)
            if channelBuffer.isEmpty {
                guard runningStatus != 0 else { continue }
                channelBuffer = [runningStatus]
                expectedChannelLength = Self.expectedLength(for: runningStatus)
            }
            channelBuffer.append(byte)
            if channelBuffer.count >= expectedChannelLength {
                if let msg = APC64Protocol.decodeChannelMessage(bytes: channelBuffer, isDAWPort: isDAWPort) {
                    decoded.append(msg)
                }
                channelBuffer.removeAll(keepingCapacity: true)
            }
        }
        return decoded
    }

    private static func expectedLength(for status: UInt8) -> Int {
        switch status & 0xF0 {
        case 0xC0, 0xD0: return 2
        default: return 3
        }
    }
}

/// Bidirectional CoreMIDI bridge for Akai APC64 (input observation + SysEx/MIDI output).
final class MIDIObserver {
    private let onMessage: (MIDIIncoming) -> Void
    private let onPortsChanged: (_ sources: [String], _ destinations: [String]) -> Void

    private var client = MIDIClientRef()
    private var outputPort = MIDIPortRef()
    private var inputPorts: [MIDIEndpointRef: (port: MIDIPortRef, name: String, parser: MIDIStreamParser)] = [:]
    private var destinations: [String: MIDIEndpointRef] = [:]
    private var timer: DispatchSourceTimer?
    private let lock = NSLock()
    private var lastSourceNames: [String] = []
    private var lastDestinationNames: [String] = []

    init(
        onMessage: @escaping (MIDIIncoming) -> Void,
        onPortsChanged: @escaping (_ sources: [String], _ destinations: [String]) -> Void
    ) {
        self.onMessage = onMessage
        self.onPortsChanged = onPortsChanged
    }

    deinit {
        stop()
    }

    func start() {
        MIDIClientCreate("APC64 Proxy" as CFString, nil, nil, &client)
        MIDIOutputPortCreate(client, "APC64 Proxy Output" as CFString, &outputPort)
        refresh()
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + 2, repeating: 2)
        timer.setEventHandler { [weak self] in self?.refresh() }
        timer.resume()
        self.timer = timer
    }

    func stop() {
        timer?.cancel()
        timer = nil
        lock.lock()
        for entry in inputPorts.values {
            MIDIPortDispose(entry.port)
        }
        inputPorts.removeAll()
        destinations.removeAll()
        lock.unlock()
        if outputPort != 0 {
            MIDIPortDispose(outputPort)
            outputPort = 0
        }
        if client != 0 {
            MIDIClientDispose(client)
            client = 0
        }
    }

    func dawDestination() -> MIDIEndpointRef? {
        lock.lock()
        defer { lock.unlock() }
        if let exact = destinations.first(where: { $0.key.localizedCaseInsensitiveContains("DAW") }) {
            return exact.value
        }
        // On some setups port 0 is simply named "APC64"
        if let plain = destinations.first(where: { $0.key.caseInsensitiveCompare("APC64") == .orderedSame }) {
            return plain.value
        }
        return destinations.sorted(by: { $0.key < $1.key }).first?.value
    }

    @discardableResult
    func sendChannelMIDI(_ bytes: [UInt8], portHint: String? = nil) -> Bool {
        guard !bytes.isEmpty, let dest = resolveDestination(portHint: portHint), outputPort != 0 else {
            return false
        }
        var packetList = MIDIPacketList()
        let packet = MIDIPacketListInit(&packetList)
        _ = MIDIPacketListAdd(&packetList, MemoryLayout<MIDIPacketList>.size, packet, 0, bytes.count, bytes)
        return MIDISend(outputPort, dest, &packetList) == noErr
    }

    @discardableResult
    func sendSysEx(_ bytes: [UInt8], portHint: String? = nil) -> Bool {
        guard bytes.first == 0xF0, bytes.last == 0xF7, let dest = resolveDestination(portHint: portHint) else {
            return false
        }
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bytes.count)
        buffer.initialize(from: bytes, count: bytes.count)

        let request = UnsafeMutablePointer<MIDISysexSendRequest>.allocate(capacity: 1)
        request.initialize(to: MIDISysexSendRequest(
            destination: dest,
            data: buffer,
            bytesToSend: UInt32(bytes.count),
            complete: false,
            reserved: (0, 0, 0),
            completionProc: { reqPtr in
                reqPtr.pointee.data.deallocate()
                reqPtr.deallocate()
            },
            completionRefCon: nil
        ))

        let status = MIDISendSysex(request)
        if status != noErr {
            buffer.deallocate()
            request.deallocate()
            return false
        }
        return true
    }

    private func resolveDestination(portHint: String?) -> MIDIEndpointRef? {
        if let hint = portHint, !hint.isEmpty {
            lock.lock()
            let found = destinations.first(where: { $0.key.localizedCaseInsensitiveContains(hint) })?.value
            lock.unlock()
            if let found { return found }
        }
        return dawDestination()
    }

    private func refresh() {
        var activeSources = Set<MIDIEndpointRef>()
        var currentSourceNames: [String] = []

        for index in 0..<MIDIGetNumberOfSources() {
            let source = MIDIGetSource(index)
            let label = displayName(of: source)
            guard label.localizedCaseInsensitiveContains("APC64") else { continue }
            activeSources.insert(source)
            currentSourceNames.append(label)
            lock.lock()
            let alreadyConnected = inputPorts[source] != nil
            lock.unlock()
            if !alreadyConnected {
                connect(source: source, label: label)
            }
        }

        var currentDestinations: [String: MIDIEndpointRef] = [:]
        for index in 0..<MIDIGetNumberOfDestinations() {
            let dest = MIDIGetDestination(index)
            let label = displayName(of: dest)
            guard label.localizedCaseInsensitiveContains("APC64") else { continue }
            currentDestinations[label] = dest
        }

        lock.lock()
        for endpoint in Array(inputPorts.keys) where !activeSources.contains(endpoint) {
            if let removed = inputPorts.removeValue(forKey: endpoint) {
                MIDIPortDispose(removed.port)
            }
        }
        destinations = currentDestinations
        let sortedSources = currentSourceNames.sorted()
        let sortedDests = Array(currentDestinations.keys).sorted()
        let changed = sortedSources != lastSourceNames || sortedDests != lastDestinationNames
        lastSourceNames = sortedSources
        lastDestinationNames = sortedDests
        lock.unlock()

        if changed {
            onPortsChanged(sortedSources, sortedDests)
        }
    }

    private func displayName(of endpoint: MIDIEndpointRef) -> String {
        var value: Unmanaged<CFString>?
        if MIDIObjectGetStringProperty(endpoint, kMIDIPropertyDisplayName, &value) == noErr, let value {
            return value.takeRetainedValue() as String
        }
        return "APC64 endpoint"
    }

    private func connect(source: MIDIEndpointRef, label: String) {
        var port = MIDIPortRef()
        let parser = MIDIStreamParser()
        let isDAW = label.localizedCaseInsensitiveContains("DAW") || label.caseInsensitiveCompare("APC64") == .orderedSame
        let handler = onMessage

        let status = MIDIInputPortCreateWithBlock(client, "APC64 In \(label)" as CFString, &port) { packetListPtr, _ in
            let bytes = Self.extractBytes(from: packetListPtr)
            let messages = parser.feed(bytes, isDAWPort: isDAW)
            for msg in messages {
                handler(MIDIIncoming(source: label, isDAWPort: isDAW, message: msg))
            }
        }

        if status == noErr, MIDIPortConnectSource(port, source, nil) == noErr {
            lock.lock()
            inputPorts[source] = (port: port, name: label, parser: parser)
            lock.unlock()
        } else if port != 0 {
            MIDIPortDispose(port)
        }
    }

    private static func extractBytes(from packetListPtr: UnsafePointer<MIDIPacketList>) -> [UInt8] {
        var result: [UInt8] = []
        let numPackets = Int(packetListPtr.pointee.numPackets)
        guard numPackets > 0 else { return result }

        // Walk variable-length MIDIPacket chain safely via raw pointer arithmetic
        var current = UnsafeRawPointer(packetListPtr).advanced(by: MemoryLayout<MIDIPacketList>.offset(of: \.packet)!)
        for _ in 0..<numPackets {
            let packet = current.assumingMemoryBound(to: MIDIPacket.self)
            let length = Int(packet.pointee.length)
            if length > 0 {
                let dataPtr = current.advanced(by: MemoryLayout<MIDIPacket>.offset(of: \.data)!)
                let buffer = UnsafeBufferPointer(start: dataPtr.assumingMemoryBound(to: UInt8.self), count: length)
                result.append(contentsOf: buffer)
            }
            let nextPtr = MIDIPacketNext(packet)
            current = UnsafeRawPointer(nextPtr)
        }
        return result
    }
}
