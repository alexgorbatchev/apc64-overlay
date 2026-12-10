import CoreMIDI
import XCTest
@testable import OverlayCore

/// Sends through a real CoreMIDI virtual destination, so CoreMIDI runs the SysEx completion
/// callback exactly as it does for a hardware port.
final class MIDIObserverTests: XCTestCase {
    func testSysExReachesTheDestinationAndCompletesWithoutCrashing() throws {
        let token = "PadCoach Test \(UUID().uuidString.prefix(8))"
        let received = expectation(description: "virtual destination receives the SysEx frames")
        received.expectedFulfillmentCount = 3
        let framer = MIDIStreamFramer()
        let frames = LockedFrames()

        var client = MIDIClientRef()
        XCTAssertEqual(MIDIClientCreate("\(token) Sink" as CFString, nil, nil, &client), noErr)
        defer { MIDIClientDispose(client) }
        var sink = MIDIEndpointRef()
        let status = MIDIDestinationCreateWithBlock(client, token as CFString, &sink) { packetList, _ in
            for packet in packetList.unsafeSequence() {
                let bytes = withUnsafeBytes(of: packet.pointee.data) { Array($0.prefix(Int(packet.pointee.length))) }
                for message in framer.feed(bytes) {
                    frames.append(message)
                    received.fulfill()
                }
            }
        }
        XCTAssertEqual(status, noErr)
        defer { MIDIEndpointDispose(sink) }

        let observer = MIDIObserver(
            selection: MIDIPortSelection(clientName: "\(token) Observer", belongsToDevice: { $0.contains(token) }, isPrimary: { $0.contains(token) }),
            onMessage: { _, _, _ in },
            onPortsChanged: { _, _ in }
        )
        observer.start()
        defer { observer.stop() }

        // Several sends, including one longer than a single packet, so CoreMIDI advances the
        // request's data pointer before calling the completion handler.
        let long: [UInt8] = [0xF0] + (0..<600).map { UInt8($0 % 0x80) } + [0xF7]
        let messages: [[UInt8]] = [[0xF0, 0x47, 0x7F, 0x53, 0xF7], long, [0xF0, 0x00, 0x20, 0x29, 0xF7]]
        for message in messages {
            XCTAssertTrue(observer.sendSysEx(message, portHint: nil))
        }

        wait(for: [received], timeout: 5)
        XCTAssertEqual(frames.all, messages)
        // Give CoreMIDI time to run the last completion callback, which frees the buffers.
        Thread.sleep(forTimeInterval: 0.5)
    }
}

private final class LockedFrames {
    private let lock = NSLock()
    private var frames: [[UInt8]] = []

    func append(_ frame: [UInt8]) {
        lock.lock()
        frames.append(frame)
        lock.unlock()
    }

    var all: [[UInt8]] {
        lock.lock()
        defer { lock.unlock() }
        return frames
    }
}
