import XCTest
@testable import APC64Overlay
final class APC64OverlayTests: XCTestCase { func testTargetDefaultsToKnownPad() { XCTAssertEqual(Target().id, "pad:4,4") }; func testTargetEncodesMeaningfulInstruction() throws { let data = try JSONEncoder().encode(Target(id: "play", instruction: "Start playback")); XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("Start playback")) } }
