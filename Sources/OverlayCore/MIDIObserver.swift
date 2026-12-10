import CoreMIDI
import Foundation

/// Splits raw MIDI 1.0 byte streams into complete messages: channel messages (with running
/// status) and SysEx frames reassembled across packets. Real-time bytes are dropped, and a
/// status byte interrupting a SysEx frame abandons it.
public final class MIDIStreamFramer {
    private var inSysEx = false
    private var sysExBuffer: [UInt8] = []
    private var runningStatus: UInt8 = 0
    private var channelBuffer: [UInt8] = []
    private var expectedChannelLength = 0

    public init() {}

    public func feed(_ bytes: [UInt8]) -> [[UInt8]] {
        var messages: [[UInt8]] = []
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
                    messages.append(sysExBuffer)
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
                messages.append(channelBuffer)
                channelBuffer.removeAll(keepingCapacity: true)
            }
        }
        return messages
    }

    private static func expectedLength(for status: UInt8) -> Int {
        switch status & 0xF0 {
        case 0xC0, 0xD0: return 2
        default: return 3
        }
    }
}

/// Which CoreMIDI endpoints belong to a device, and which of them is its control port.
public struct MIDIPortSelection {
    /// Display names of the device's endpoints (e.g. names containing the product name).
    public var belongsToDevice: (String) -> Bool
    /// The control (DAW) port: the default destination and the port flagged as primary.
    public var isPrimary: (String) -> Bool
    /// Client name shown to CoreMIDI.
    public var clientName: String

    public init(clientName: String, belongsToDevice: @escaping (String) -> Bool, isPrimary: @escaping (String) -> Bool) {
        self.clientName = clientName
        self.belongsToDevice = belongsToDevice
        self.isPrimary = isPrimary
    }
}

/// Sends MIDI and SysEx to one device and delivers complete incoming messages per port.
public protocol MIDITransport: AnyObject {
    @discardableResult func sendChannelMIDI(_ bytes: [UInt8], portHint: String?) -> Bool
    @discardableResult func sendSysEx(_ bytes: [UInt8], portHint: String?) -> Bool
}

/// Bidirectional CoreMIDI bridge for one device family: watches its endpoints (polling for
/// hot-plug), frames incoming bytes per source, and sends to a destination chosen by a port
/// name hint (defaulting to the primary port).
public final class MIDIObserver: MIDITransport {
    public typealias MessageHandler = (_ source: String, _ isPrimary: Bool, _ message: [UInt8]) -> Void

    private let selection: MIDIPortSelection
    private let onMessage: MessageHandler
    private let onPortsChanged: (_ sources: [String], _ destinations: [String]) -> Void

    private var client = MIDIClientRef()
    private var outputPort = MIDIPortRef()
    private var inputPorts: [MIDIEndpointRef: (port: MIDIPortRef, name: String, framer: MIDIStreamFramer)] = [:]
    private var destinations: [String: MIDIEndpointRef] = [:]
    private var timer: DispatchSourceTimer?
    private let lock = NSLock()
    private var lastSourceNames: [String] = []
    private var lastDestinationNames: [String] = []

    public init(
        selection: MIDIPortSelection,
        onMessage: @escaping MessageHandler,
        onPortsChanged: @escaping (_ sources: [String], _ destinations: [String]) -> Void
    ) {
        self.selection = selection
        self.onMessage = onMessage
        self.onPortsChanged = onPortsChanged
    }

    deinit {
        stop()
    }

    public func start() {
        MIDIClientCreate(selection.clientName as CFString, nil, nil, &client)
        MIDIOutputPortCreate(client, "\(selection.clientName) Output" as CFString, &outputPort)
        refresh()
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + 2, repeating: 2)
        timer.setEventHandler { [weak self] in self?.refresh() }
        timer.resume()
        self.timer = timer
    }

    public func stop() {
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

    private func primaryDestination() -> MIDIEndpointRef? {
        lock.lock()
        defer { lock.unlock() }
        if let primary = destinations.first(where: { selection.isPrimary($0.key) }) {
            return primary.value
        }
        return destinations.sorted(by: { $0.key < $1.key }).first?.value
    }

    @discardableResult
    public func sendChannelMIDI(_ bytes: [UInt8], portHint: String? = nil) -> Bool {
        guard !bytes.isEmpty, let dest = resolveDestination(portHint: portHint), outputPort != 0 else {
            return false
        }
        var packetList = MIDIPacketList()
        let packet = MIDIPacketListInit(&packetList)
        _ = MIDIPacketListAdd(&packetList, MemoryLayout<MIDIPacketList>.size, packet, 0, bytes.count, bytes)
        return MIDISend(outputPort, dest, &packetList) == noErr
    }

    @discardableResult
    public func sendSysEx(_ bytes: [UInt8], portHint: String? = nil) -> Bool {
        guard bytes.first == 0xF0, bytes.last == 0xF7, let dest = resolveDestination(portHint: portHint) else {
            return false
        }
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bytes.count)
        buffer.initialize(from: bytes, count: bytes.count)

        // CoreMIDI advances `data` as it sends, so by completion it no longer points at the
        // allocation. The refCon carries the original buffer for the completion to free.
        let request = UnsafeMutablePointer<MIDISysexSendRequest>.allocate(capacity: 1)
        request.initialize(to: MIDISysexSendRequest(
            destination: dest,
            data: buffer,
            bytesToSend: UInt32(bytes.count),
            complete: false,
            reserved: (0, 0, 0),
            completionProc: { reqPtr in
                reqPtr.pointee.completionRefCon?.assumingMemoryBound(to: UInt8.self).deallocate()
                reqPtr.deallocate()
            },
            completionRefCon: UnsafeMutableRawPointer(buffer)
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
        return primaryDestination()
    }

    private func refresh() {
        var activeSources = Set<MIDIEndpointRef>()
        var currentSourceNames: [String] = []

        for index in 0..<MIDIGetNumberOfSources() {
            let source = MIDIGetSource(index)
            let label = displayName(of: source)
            guard selection.belongsToDevice(label) else { continue }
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
            guard selection.belongsToDevice(label) else { continue }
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
        return "MIDI endpoint"
    }

    private func connect(source: MIDIEndpointRef, label: String) {
        var port = MIDIPortRef()
        let framer = MIDIStreamFramer()
        let isPrimary = selection.isPrimary(label)
        let handler = onMessage

        let status = MIDIInputPortCreateWithBlock(client, "\(selection.clientName) In \(label)" as CFString, &port) { packetListPtr, _ in
            let bytes = Self.extractBytes(from: packetListPtr)
            for message in framer.feed(bytes) {
                handler(label, isPrimary, message)
            }
        }

        if status == noErr, MIDIPortConnectSource(port, source, nil) == noErr {
            lock.lock()
            inputPorts[source] = (port: port, name: label, framer: framer)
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
