import AppKit
import SwiftUI
import XCTest
@testable import PadCoach
@testable import APC64Kit
@testable import OverlayCore

final class MockAPC64Transport: APC64Transport {
    var sentChannel: [([UInt8], String?)] = []
    var sentSysEx: [([UInt8], String?)] = []
    var onSysExSent: (([UInt8]) -> Void)?

    @discardableResult
    func sendChannelMIDI(_ bytes: [UInt8], portHint: String?) -> Bool {
        sentChannel.append((bytes, portHint))
        return true
    }

    @discardableResult
    func sendSysEx(_ bytes: [UInt8], portHint: String?) -> Bool {
        sentSysEx.append((bytes, portHint))
        onSysExSent?(bytes)
        return true
    }
}

final class PadCoachTests: XCTestCase {
    func testNeutralDefaultAndAllVisibleControlIDsValidate() {
        XCTAssertEqual(Target().id, "none")
        XCTAssertTrue(ControlID.valid("step-seq"))
        XCTAssertTrue(ControlID.valid("play"))
        XCTAssertTrue(ControlID.valid("track:8"))
        XCTAssertTrue(ControlID.valid("pad:8,8"))
        XCTAssertTrue(ControlID.valid("pad:-3,4"))
        XCTAssertTrue(ControlID.valid("pad:-1,-1"))
        XCTAssertTrue(ControlID.valid("pad:1,-2"))
        XCTAssertEqual(ControlID.normalize("pad:-3,4"), "pad:6,4")
        XCTAssertEqual(ControlID.normalize("pad:-1,-1"), "pad:8,8")
        XCTAssertEqual(ControlID.normalize("pad:-8,-8"), "pad:1,1")
        XCTAssertEqual(ControlID.normalize("pad:1,-2"), "pad:1,7")
        XCTAssertFalse(ControlID.valid("pad:0,1"))
        XCTAssertFalse(ControlID.valid("pad:1,0"))
        XCTAssertFalse(ControlID.valid("pad:-9,1"))
        XCTAssertFalse(ControlID.valid("pad:9,1"))
        XCTAssertTrue(ControlID.valid("scene:8"))
        XCTAssertFalse(ControlID.valid("scene:9"))
        XCTAssertTrue(ControlID.valid("strip:left:4"))
        XCTAssertTrue(ControlID.valid("strip:right:4"))
        XCTAssertFalse(ControlID.valid("strip:left:5"))
        XCTAssertFalse(ControlID.valid("strip:right:0"))
        XCTAssertTrue(ControlID.valid("track-control:8"))
        XCTAssertFalse(ControlID.valid("track-control:9"))
    }

    func testFaceplateAssetAndCompleteHardwareGeometry() {
        XCTAssertNotNil(FaceplateAssets.faceplateImage, "Bundled APC64 faceplate background image must load")
        XCTAssertEqual(FaceplateLayout.controls.count, 128)
        XCTAssertEqual(FaceplateLayout.controlsByID.count, 128, "Every control ID must be unique")

        let canvas = CGRect(origin: .zero, size: FaceplateLayout.canvasSize)
        for control in FaceplateLayout.controls {
            XCTAssertTrue(ControlID.valid(control.id), "Layout control \(control.id) must be a valid ControlID")
            XCTAssertTrue(canvas.contains(control.rect), "Control \(control.id) rect \(control.rect) must stay within canvas \(canvas)")
            XCTAssertFalse(control.displayName.isEmpty)
            XCTAssertLessThanOrEqual(control.displayName.count, 10, "Badge name \(control.displayName) should stay compact")
        }

        let firstPad = FaceplateLayout.pad(0, 0)
        let lastPad = FaceplateLayout.pad(7, 7)
        XCTAssertEqual(firstPad.x, 138.557, accuracy: 0.05)
        XCTAssertEqual(firstPad.y, 58.913, accuracy: 0.05)
        XCTAssertEqual(lastPad.x, 366.316, accuracy: 0.05)
        XCTAssertEqual(lastPad.y, 286.672, accuracy: 0.05)
        XCTAssertEqual(FaceplateLayout.control(for: "pad:4,4")?.shape, .chamferedPad(.bottomRight))
        XCTAssertEqual(FaceplateLayout.control(for: "pad:4,5")?.shape, .chamferedPad(.bottomLeft))
        XCTAssertEqual(FaceplateLayout.control(for: "pad:5,4")?.shape, .chamferedPad(.topRight))
        XCTAssertEqual(FaceplateLayout.control(for: "pad:5,5")?.shape, .chamferedPad(.topLeft))
        XCTAssertEqual(FaceplateLayout.control(for: "encoder")?.shape, .circle)
        XCTAssertEqual(FaceplateLayout.control(for: "left")?.shape, .cursor(.left))
        XCTAssertEqual(FaceplateLayout.control(for: "right")?.shape, .cursor(.right))
        XCTAssertEqual(FaceplateLayout.control(for: "up")?.shape, .cursor(.up))
        XCTAssertEqual(FaceplateLayout.control(for: "down")?.shape, .cursor(.down))

        // Verify all 72 touch strip LED indicator dots (9 per strip) stay within canvas and rise bottom-to-top
        for strip in 1...8 {
            let dots = FaceplateLayout.stripLEDDots(for: strip)
            XCTAssertEqual(dots.count, 9)
            for dot in dots {
                XCTAssertTrue(canvas.contains(dot), "Strip \(strip) LED dot \(dot) outside canvas")
            }
            XCTAssertGreaterThan(dots[0].y, dots[8].y, "Strip \(strip) LED dots must order bottom-to-top")
        }
    }

    func testProtocolPack7AndSysExRoundTrips() {
        // 56 raw bytes (Global Settings) -> 64 packed bytes
        let rawGlobal = (0..<56).map { UInt8(($0 * 37 + 13) & 0xFF) }
        let packedGlobal = APC64Protocol.pack7(rawGlobal)
        XCTAssertEqual(packedGlobal.count, 64)
        XCTAssertTrue(packedGlobal.allSatisfy { $0 <= 0x7F })
        XCTAssertEqual(APC64Protocol.unpack7(packedGlobal), rawGlobal)

        // 880 raw bytes (Project slot) -> 1006 packed bytes
        let rawProject = (0..<880).map { UInt8(($0 * 73 + 5) & 0xFF) }
        let packedProject = APC64Protocol.pack7(rawProject)
        XCTAssertEqual(packedProject.count, 1006)
        XCTAssertTrue(packedProject.allSatisfy { $0 <= 0x7F })
        XCTAssertEqual(APC64Protocol.unpack7(packedProject), rawProject)

        // Global Settings SysEx round-trip
        var gs = APC64GlobalSettings(rawBytes: [UInt8](repeating: 0, count: 56))
        gs.deviceMode = 1
        gs.standaloneSync = 1
        gs.syncOutMask = 0x03
        gs.ledLevel = 2
        let gsFrame = APC64Protocol.encodeGlobalSettings(gs)
        XCTAssertEqual(gsFrame.prefix(7), [0xF0, 0x47, 0x00, 0x53, 0x18, 0x00, 0x40])
        if case .globalSettingsReply(let decoded) = APC64Protocol.decodeSysEx(gsFrame) {
            XCTAssertEqual(decoded.deviceModeName, "standalone")
            XCTAssertEqual(decoded.standaloneSyncName, "usb")
            XCTAssertEqual(decoded.ledPercent, 75)
        } else {
            XCTFail("Expected globalSettingsReply")
        }

        // Project Slot 0 SysEx round-trip
        var projBytes = [UInt8](repeating: 0, count: 880)
        projBytes[0] = 0 // C
        projBytes[1] = 1 // poly AT on
        projBytes[2] = 1 // ch 1
        projBytes[3] = 3 // octave 3 -> note 36
        projBytes[4] = 255 // rest R
        let project = APC64Project(slot: 0, rawBytes: projBytes)
        let projFrame = APC64Protocol.encodeProject(project)
        XCTAssertEqual(projFrame.count, 1015)
        if case .projectReply(let decoded) = APC64Protocol.decodeSysEx(projFrame) {
            XCTAssertEqual(decoded.slot, 0)
            XCTAssertEqual(decoded.pads.count, 64)
            XCTAssertEqual(decoded.strips.count, 8)
            XCTAssertEqual(decoded.pads[0].controlID, "pad:8,1")
            XCTAssertEqual(decoded.pads[0].midiNote, 36)
            XCTAssertTrue(decoded.pads[0].polyAftertouch)
            XCTAssertEqual(decoded.pads[63].controlID, "pad:1,8")
        } else {
            XCTFail("Expected projectReply")
        }

        // Identity reply decoding (firmware 1.2.1.6)
        let idReply: [UInt8] = [
            0xF0, 0x7E, 0x00, 0x06, 0x02, 0x47, 0x53, 0x00, 0x19,
            0x01, 0x02, 0x01, 0x06,
            0x00, 0x00, 0x00, 0x00, 0x00,
        ] + Array("A12345678901234".utf8) + [0x00, 0xF7]
        if case .identityReply(let id) = APC64Protocol.decodeSysEx(idReply) {
            XCTAssertEqual(id.firmware, "1.2.1.6")
            XCTAssertEqual(id.serial, "A12345678901234")
        } else {
            XCTFail("Expected identityReply")
        }

        // OLED encoding
        let oled = APC64Protocol.oledText(row: 0, text: "STEP SEQ")
        XCTAssertEqual(oled, [0xF0, 0x47, 0x00, 0x53, 0x10, 0x00, 0x0A, 0x00] + Array("STEP SEQ".utf8) + [0x00, 0xF7])
    }

    func testMIDIStreamParserHandlesFragmentedSysExClockAndDAWControls() {
        let parser = MIDIStreamParser()

        // Fragmented mode report with interleaved MIDI clock (0xF8)
        let part1: [UInt8] = [0xF0, 0x47, 0x00, 0xF8, 0x53]
        let part2: [UInt8] = [0x19, 0x00, 0x01, 0x06, 0xF7]
        XCTAssertTrue(parser.feed(part1, isDAWPort: true).isEmpty)
        XCTAssertEqual(parser.feed(part2, isDAWPort: true), [.padModeReport(.stepSeq)])

        // DAW surface press, release, encoder turn, strip pitch bend
        let dawBytes: [UInt8] = [
            0x90, 91, 127, // PLAY press
            0x80, 91, 0, // PLAY release
            0xB0, 0x5A, 127, // Encoder CCW (-1)
            0xE2, 0x00, 0x40, // Strip 3 (ch 3) pitch bend midpoint 8192
        ]
        let decoded = parser.feed(dawBytes, isDAWPort: true)
        XCTAssertEqual(decoded, [
            .controlPress(controlID: "play", velocity: 127),
            .controlRelease(controlID: "play"),
            .encoderTurn(delta: -1),
            .stripValue(stripIndex: 3, controlID: "strip:left:3", value14Bit: 8192),
        ])

        // Notes port with velocity + poly aftertouch
        let notesDecoded = parser.feed([0x90, 60, 110, 0xA0, 60, 88], isDAWPort: false)
        XCTAssertEqual(notesDecoded, [
            .noteOn(channel: 1, note: 60, velocity: 110),
            .polyAftertouch(channel: 1, note: 60, pressure: 88),
        ])
    }

    @MainActor
    func testProxyCommandsStateEventsAndShutdownRelease() async {
        let model = OverlayModel(startServices: false, autoClaimDAW: true)
        let mock = MockAPC64Transport()
        model.transport = mock

        // Simulate APC64 connecting with all 4 ports
        model.updatePorts(
            sources: ["APC64 DAW", "APC64 Notes", "APC64 MIDI", "APC64 Custom"],
            destinations: ["APC64 DAW", "APC64 Notes", "APC64 MIDI", "APC64 Custom"]
        )
        XCTAssertEqual(model.ownership, .activeDAW)
        XCTAssertTrue(mock.sentSysEx.contains(where: { $0.0 == APC64Protocol.dawModeEnable }))

        // Highlight & clear (including negative pad coordinates)
        XCTAssertEqual(model.handle("highlight pad:-3,4 3rd from bottom").text(), "ok")
        XCTAssertTrue(model.handle("target").text().contains("pad:6,4"))
        XCTAssertEqual(model.handle("highlight pad:3,6 Add snare").text(), "ok")
        XCTAssertTrue(model.handle("target").text().contains("pad:3,6"))
        XCTAssertTrue(model.handle("highlight invalid-id").text().hasPrefix("error:"))

        // Mode switch, OLED, LED (including negative pad coordinates), Strip LED
        XCTAssertEqual(model.handle("mode step-seq").text(), "ok")
        XCTAssertEqual(model.deviceMode, .stepSeq)
        XCTAssertEqual(model.handle("oled 0 ADD SNARE").text(), "ok")
        XCTAssertEqual(model.oledLines[0], "ADD SNARE")
        XCTAssertEqual(model.handle("oled 2 THIRD LINE").text(), "ok")
        XCTAssertEqual(model.oledLines[2], "THIRD LINE")
        XCTAssertEqual(mock.sentSysEx.last?.0, APC64Protocol.oledText(row: 2, text: "THIRD LINE"))
        XCTAssertTrue(model.handle("oled 3 NOPE").text().hasPrefix("error:"))
        XCTAssertEqual(model.handle("oled-color 13").text(), "ok")
        XCTAssertEqual(model.handle("led pad:-3,4 21 6").text(), "ok")
        XCTAssertEqual(mock.sentChannel.last?.0, [0x96, 19, 21])
        XCTAssertEqual(model.handle("led pad:3,6 13 6").text(), "ok")
        XCTAssertEqual(model.handle("strip-led 1 1 21 8192").text(), "ok")

        // Ingest incoming hardware presses & notes, then poll events since seq
        let beforeSeq = model.events.first?.seq ?? 0
        model.ingest(MIDIIncoming(source: "APC64 DAW", isDAWPort: true, message: .controlPress(controlID: "shift", velocity: 127)))
        model.ingest(MIDIIncoming(source: "APC64 Notes", isDAWPort: false, message: .noteOn(channel: 1, note: 60, velocity: 112)))
        XCTAssertTrue(model.heldControls.contains("shift"))
        let eventsText = model.handle("events \(beforeSeq)").text()
        XCTAssertTrue(eventsText.contains("SHIFT pressed"))
        XCTAssertTrue(eventsText.contains("Note On C4"))

        // Async identity query with mock hardware reply
        mock.onSysExSent = { bytes in
            if bytes == APC64Protocol.identityRequest {
                Task { @MainActor in
                    model.ingest(MIDIIncoming(source: "APC64 DAW", isDAWPort: true, message: .identityReply(APC64Identity(firmware: "1.2.1.6", serial: "SN001"))))
                }
            }
        }
        let idResponse = await model.handleAsync("identity")
        XCTAssertTrue(idResponse.text().contains("1.2.1.6"))

        // State JSON contains full telemetry
        let stateText = model.handle("state").text()
        XCTAssertTrue(stateText.contains("\"currentMode\":\"step-seq\""))
        XCTAssertTrue(stateText.contains("\"dawModeActive\":true"))
        XCTAssertTrue(stateText.contains("\"firmware\":\"1.2.1.6\""))

        // Clean shutdown sends DAW mode disable
        mock.sentSysEx.removeAll()
        model.shutdown()
        XCTAssertEqual(mock.sentSysEx.last?.0, APC64Protocol.dawModeDisable)
        XCTAssertEqual(model.ownership, .passive)
    }

    @MainActor
    func testIncrementalSequenceFlagsShowReplaceRemoveAndAutoAdvance() {
        let model = OverlayModel(startServices: false, autoClaimDAW: true)

        // One-shot show with negative pad coordinates and spaces in text/expect
        let showRes = model.handle(#"show pad:-3,4 --color green --text "Check pad (3rd from bottom)" --expect "Pad should be lit green""#)
        XCTAssertTrue(showRes.text().contains("\"pad:6,4\""))
        XCTAssertEqual(model.activePrimaryControls, ["pad:6,4"])
        XCTAssertEqual(model.activeExpectedColor, "green")
        XCTAssertEqual(model.activeExpectedText, "Pad should be lit green")

        // Incremental sequence build
        XCTAssertTrue(model.handle(#"seq start "Step Seq Kick" --auto-advance"#).text().contains("\"totalSteps\":0"))
        XCTAssertTrue(model.handle(#"seq add step-seq --text "Press Step Seq" --oled "STEP SEQ""#).text().contains("\"totalSteps\":1"))
        XCTAssertTrue(model.handle(#"seq add quantize --hold shift --text "Hold Shift and press Quantize" --oled "RECORD QUANT""#).text().contains("\"totalSteps\":2"))

        // Bad step 3 errors cleanly without losing steps 1 and 2
        XCTAssertTrue(model.handle(#"seq add bad-ctrl --color red"#).text().hasPrefix("error:"))
        XCTAssertEqual(model.sequence?.steps.count, 2)

        // Retry step 3 succeeds
        XCTAssertTrue(model.handle(#"seq add pad:1,1 --color red --oled "STEP 1 KICK" --text "Tap Pad 1,1 for kick" --expect "Pad turns red and triggers kick""#).text().contains("\"totalSteps\":3"))
        XCTAssertEqual(model.sequence?.currentIndex, 0)
        XCTAssertEqual(model.activeExpectedOled, "STEP SEQ")

        // Replace step 3 in place, then restore
        XCTAssertTrue(model.handle(#"seq replace 3 pad:-1,1 --color blue --text "Bottom left blue""#).text().contains("\"pad:8,1\""))
        XCTAssertEqual(model.sequence?.steps[2].controls, ["pad:8,1"])
        XCTAssertTrue(model.handle(#"seq replace 3 pad:1,1 --color red --oled "STEP 1 KICK" --text "Tap Pad 1,1 for kick" --expect "Pad turns red and triggers kick""#).text().contains("\"pad:1,1\""))

        // Step 1 auto-advances when hardware reports Step Seq mode
        model.ingest(MIDIIncoming(source: "APC64 DAW", isDAWPort: true, message: .padModeReport(.stepSeq)))
        XCTAssertEqual(model.sequence?.steps[0].observed, true)
        XCTAssertEqual(model.sequence?.steps[0].completed, true)
        XCTAssertEqual(model.sequence?.currentIndex, 1)
        XCTAssertEqual(model.activeHoldControls, ["shift"])
        XCTAssertEqual(model.activePrimaryControls, ["quantize"])

        // Pressing quantize WITHOUT holding shift does NOT satisfy combo step 2
        model.ingest(MIDIIncoming(source: "APC64 DAW", isDAWPort: true, message: .controlPress(controlID: "quantize", velocity: 127)))
        XCTAssertEqual(model.sequence?.currentIndex, 1)

        // Holding shift + pressing quantize satisfies combo step 2 and auto-advances to step 3
        model.ingest(MIDIIncoming(source: "APC64 DAW", isDAWPort: true, message: .controlPress(controlID: "shift", velocity: 127)))
        model.ingest(MIDIIncoming(source: "APC64 DAW", isDAWPort: true, message: .controlPress(controlID: "quantize", velocity: 127)))
        XCTAssertEqual(model.sequence?.currentIndex, 2)
        XCTAssertEqual(model.activeExpectedColor, "red")
        XCTAssertEqual(model.activeExpectedText, "Pad turns red and triggers kick")

        // Manual navigation, remove, and clear
        XCTAssertTrue(model.handle("prev").text().contains("\"currentStep\":2"))
        XCTAssertTrue(model.handle("step 3").text().contains("\"currentStep\":3"))
        XCTAssertTrue(model.handle("next").text().contains("\"finished\":true"))
        XCTAssertTrue(model.handle("seq remove 2").text().contains("\"totalSteps\":2"))
        XCTAssertEqual(model.sequence?.steps.map(\.index), [1, 2])
        XCTAssertEqual(model.handle("clear").text(), "ok")
        XCTAssertNil(model.sequence)

        // Unknown flags are rejected explicitly
        XCTAssertTrue(model.handle("seq add pad:1,1 --bogus foo").text().hasPrefix("error:"))
    }

    @MainActor
    func testExact128ColorPaletteAndNamedHexLEDCommands() {
        XCTAssertEqual(APC64Palette.rgbHexTable.count, 128)
        XCTAssertEqual(APC64Palette.parseIndex("off"), 0)
        XCTAssertEqual(APC64Palette.parseIndex("white"), 3)
        XCTAssertEqual(APC64Palette.parseIndex("red"), 5)
        XCTAssertEqual(APC64Palette.parseIndex("green"), 21)
        XCTAssertEqual(APC64Palette.parseIndex("cyan"), 37)
        XCTAssertEqual(APC64Palette.parseIndex("blue"), 45)
        XCTAssertEqual(APC64Palette.parseIndex("magenta"), 53)
        XCTAssertEqual(APC64Palette.parseIndex("127"), 127)
        XCTAssertNil(APC64Palette.parseIndex("128"))
        XCTAssertNil(APC64Palette.parseIndex("not-a-color"))

        // Exact hex match against Ableton/APC64 green (#00ff00 -> 21) and red (#ff0000 -> 5)
        XCTAssertEqual(APC64Palette.parseIndex("#00ff00"), 21)
        XCTAssertEqual(APC64Palette.parseIndex("#ff0000"), 5)
        XCTAssertEqual(APC64Palette.parseIndex("#0000ff"), 45)
        XCTAssertEqual(APC64Palette.parseRGBBytes("#ff5400"), [255, 84, 0])
        XCTAssertEqual(APC64Palette.parseRGBBytes("green"), [0, 255, 0])

        let model = OverlayModel(startServices: false, autoClaimDAW: true)
        let mock = MockAPC64Transport()
        model.transport = mock
        XCTAssertEqual(model.handle("led pad:-3,4 green 6").text(), "ok")
        XCTAssertEqual(mock.sentChannel.last?.0, [0x96, 19, 21])
        XCTAssertEqual(model.handle("led pad:1,1 #ff0000 6").text(), "ok")
        XCTAssertEqual(mock.sentChannel.last?.0, [0x96, 56, 5])
        XCTAssertEqual(model.handle("oled-color cyan").text(), "ok")
        XCTAssertEqual(mock.sentChannel.last?.0, APC64Protocol.oledBacklight(color: 37))
        XCTAssertEqual(model.handle("strip-led 1 1 #00ff00 9000").text(), "ok")
        XCTAssertEqual(model.stripLEDColors[1], 21)
    }

    @MainActor
    func testLiveChordRecognitionAndNoteViewCalibration() {
        // Pure recognizer checks across major, minor, 7th, inversion, power chord
        XCTAssertEqual(ChordRecognizer.recognize([60, 64, 67])?.symbol, "C")
        XCTAssertEqual(ChordRecognizer.recognize([69, 72, 76])?.symbol, "Am")
        XCTAssertEqual(ChordRecognizer.recognize([60, 64, 67, 71])?.symbol, "Cmaj7")
        XCTAssertEqual(ChordRecognizer.recognize([67, 71, 74, 77])?.symbol, "G7")
        XCTAssertEqual(ChordRecognizer.recognize([64, 67, 72])?.symbol, "C/E")
        XCTAssertEqual(ChordRecognizer.recognize([48, 55])?.symbol, "C5")
        XCTAssertNil(ChordRecognizer.recognize([60]))

        // Interactive 2-tap Note calibration (chromatic 4ths: bottom-left C2=36, top-right F#5=78)
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("apc64-cal-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let model = OverlayModel(startServices: false, autoClaimDAW: false, runtimeDirectory: tempDir, backupsDirectory: tempDir)

        XCTAssertTrue(model.handle("calibrate start").text().contains("waiting-bottom-left"))
        XCTAssertEqual(model.calibrationPhase, .waitingBottomLeft)

        model.ingest(MIDIIncoming(source: "APC64 Notes", isDAWPort: false, message: .noteOn(channel: 1, note: 36, velocity: 100)))
        XCTAssertEqual(model.calibrationPhase, .waitingTopRight(bottomLeftNote: 36))
        model.ingest(MIDIIncoming(source: "APC64 Notes", isDAWPort: false, message: .noteOff(channel: 1, note: 36, velocity: 0)))

        model.ingest(MIDIIncoming(source: "APC64 Notes", isDAWPort: false, message: .noteOn(channel: 1, note: 78, velocity: 100)))
        XCTAssertEqual(model.calibrationPhase, .idle)
        XCTAssertEqual(model.noteCalibration?.layoutGuess, "chromatic-4ths")
        XCTAssertEqual(model.noteCalibration?.rowStep, 5)
        XCTAssertEqual(model.noteCalibration?.colStep, 1)
        model.ingest(MIDIIncoming(source: "APC64 Notes", isDAWPort: false, message: .noteOff(channel: 1, note: 78, velocity: 0)))

        // Until the device reports Note view, notes cannot be placed on pads with certainty.
        model.ingest(MIDIIncoming(source: "APC64 Notes", isDAWPort: false, message: .noteOn(channel: 1, note: 60, velocity: 108)))
        XCTAssertTrue(model.calibratedHeldPads.isEmpty, "unknown view: no calibrated pads")
        model.ingest(MIDIIncoming(source: "APC64 Notes", isDAWPort: false, message: .noteOff(channel: 1, note: 60, velocity: 0)))
        model.ingest(MIDIIncoming(source: "APC64 DAW", isDAWPort: true, message: .padModeReport(.note)))

        // Play Cmaj7 (C4=60, E4=64, G4=67, B4=71) and verify both chord detection + calibrated pad illumination
        for note: UInt8 in [60, 64, 67, 71] {
            model.ingest(MIDIIncoming(source: "APC64 Notes", isDAWPort: false, message: .noteOn(channel: 1, note: note, velocity: 108)))
        }
        XCTAssertEqual(model.currentChord?.symbol, "Cmaj7")
        XCTAssertTrue(model.chordTrail.contains("Cmaj7"))
        XCTAssertFalse(model.calibratedHeldPads.isEmpty)
        XCTAssertTrue(model.allHeldControlsForHUD.contains("pad:4,5") || model.allHeldControlsForHUD.contains("pad:3,1"))

        let stateJSON = model.handle("state").text()
        XCTAssertTrue(stateJSON.contains("\"symbol\":\"Cmaj7\""))
        XCTAssertTrue(stateJSON.contains("\"layoutGuess\":\"chromatic-4ths\""))

        // Releasing all notes clears currentChord & calibratedHeldPads while preserving chordTrail
        for note: UInt8 in [60, 64, 67, 71] {
            model.ingest(MIDIIncoming(source: "APC64 Notes", isDAWPort: false, message: .noteOff(channel: 1, note: note, velocity: 0)))
        }
        XCTAssertNil(model.currentChord)
        XCTAssertTrue(model.calibratedHeldPads.isEmpty)
        XCTAssertTrue(model.chordTrail.contains("Cmaj7"))

        // Explicit calibrate set & clear
        XCTAssertTrue(model.handle("calibrate set C2 F#5").text().contains("\"bottomLeftNote\":36"))
        XCTAssertEqual(model.handle("calibrate clear").text(), "ok")
        XCTAssertNil(model.noteCalibration)
    }

    @MainActor
    func testGuardedGlobalAndProjectSysExEditingBackupVerifyAndRollback() async {
        let tempBackups = FileManager.default.temporaryDirectory.appendingPathComponent("apc64-backups-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempBackups) }
        let model = OverlayModel(startServices: false, autoClaimDAW: true, runtimeDirectory: tempBackups, backupsDirectory: tempBackups)
        model.sysexTimeoutSeconds = 0.25

        let mock = MockAPC64Transport()
        model.transport = mock

        // Simulated hardware memory for global settings (with non-zero unknown bytes) and project slot 0
        var hwGlobal = [UInt8](repeating: 0, count: 56)
        hwGlobal[1] = 0xAA // unknown byte that MUST survive field-level merge
        hwGlobal[40] = 0x55
        var hwProject = [UInt8](repeating: 0, count: 880)
        hwProject[11] = 0x77 // reserved pad byte b11 that MUST survive patchPad
        hwProject[20] = 0x33 // untouched pad 1 byte
        var corruptAfterWrite = false
        var sawWriteSinceArm = false

        mock.onSysExSent = { bytes in
            guard bytes.count >= 8 else { return }
            let cmd = bytes[4]
            if cmd == 0x17 { // Global Read Request
                let replyBytes = (corruptAfterWrite && sawWriteSinceArm) ? [UInt8](repeating: 0x01, count: 56) : hwGlobal
                let reply = APC64GlobalSettings(rawBytes: replyBytes)
                Task { @MainActor in
                    model.ingest(MIDIIncoming(source: "APC64 DAW", isDAWPort: true, message: .globalSettingsReply(reply)))
                }
            } else if cmd == 0x18 { // Global Write
                if corruptAfterWrite { sawWriteSinceArm = true }
                if case .globalSettingsReply(let written) = APC64Protocol.decodeSysEx(bytes) {
                    hwGlobal = written.rawBytes
                }
            } else if cmd == 0x13 { // Project Read Request
                let slot = bytes[7]
                let reply = APC64Project(slot: slot, rawBytes: hwProject)
                Task { @MainActor in
                    model.ingest(MIDIIncoming(source: "APC64 DAW", isDAWPort: true, message: .projectReply(reply)))
                }
            } else if cmd == 0x14 { // Project Write
                if case .projectReply(let written) = APC64Protocol.decodeSysEx(bytes) {
                    hwProject = written.rawBytes
                }
            }
        }

        // 1. Guarded global-set verifies read-back, preserves unknown bytes, and writes backup file
        let globalResp = await model.handleAsync("global-set mode=standalone led-level=75 sync=usb")
        XCTAssertTrue(globalResp.text().contains("\"verified\":true"))
        XCTAssertEqual(hwGlobal[20], 1)
        XCTAssertEqual(hwGlobal[21], 1)
        XCTAssertEqual(hwGlobal[55], 2)
        XCTAssertEqual(hwGlobal[1], 0xAA, "Unknown global bytes must be preserved")
        XCTAssertEqual(hwGlobal[40], 0x55, "Untouched global bytes must be preserved")

        // 2. Guarded project-pad patches only target pad and preserves reserved/neighbor bytes
        let padResp = await model.handleAsync("project-pad 0 pad:-1,1 --note C4 --color #ff0000 --aftertouch on --channel 2")
        XCTAssertTrue(padResp.text().contains("\"verified\":true"))
        XCTAssertEqual(hwProject[0], 0) // C
        XCTAssertEqual(hwProject[1], 1) // poly AT on
        XCTAssertEqual(hwProject[2], 2) // channel 2
        XCTAssertEqual(hwProject[3], 5) // octave 5 -> note 60 (C4)
        XCTAssertEqual(hwProject[4], 255) // rest R
        XCTAssertEqual(hwProject[5], 0)   // rest G
        XCTAssertEqual(hwProject[6], 0)   // rest B
        XCTAssertEqual(hwProject[11], 0x77, "Reserved pad byte must be preserved")
        XCTAssertEqual(hwProject[20], 0x33, "Other pads must be untouched")

        // 3. Guarded project-strip patches strip 1
        let stripResp = await model.handleAsync("project-strip 0 1 --cc 74 --bipolar on --channel 3 --color cyan")
        XCTAssertTrue(stripResp.text().contains("\"verified\":true"))
        let stripOff = 64 * 12
        XCTAssertEqual(hwProject[stripOff + 1], 74)
        XCTAssertEqual(hwProject[stripOff + 4], 3)
        XCTAssertEqual(hwProject[stripOff + 13], 1)

        // 4. Backup command saves global + slot 0
        let backupResp = await model.handleAsync("backup")
        XCTAssertTrue(backupResp.text().contains("\"count\":2"))

        // 5. Verification mismatch triggers automatic rollback to pre-write global state
        let preRollback = hwGlobal
        corruptAfterWrite = true
        sawWriteSinceArm = false
        let failResp = await model.handleAsync("global-set led-level=100")
        XCTAssertTrue(failResp.text().contains("rolled back"), "Expected rollback error, got \(failResp.text())")
        XCTAssertEqual(hwGlobal, preRollback, "Rollback must restore exact pre-write bytes")
    }

    @MainActor
    func testStreamingWatchDeliversNDJSONEventsOverUnixSocket() async throws {
        let model = OverlayModel(startServices: false, autoClaimDAW: false)
        let sockDir = URL(fileURLWithPath: "/tmp/apc64-w-\(String(UUID().uuidString.prefix(8)))", isDirectory: true)
        try FileManager.default.createDirectory(at: sockDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sockDir) }
        let sockURL = sockDir.appendingPathComponent("control.sock")

        let server = SocketServer(path: sockURL) { line in
            await model.handleSocketLine(line)
        }
        server.start()
        defer { server.stop() }
        try await Task.sleep(nanoseconds: 50_000_000)

        // Connect a background reader requesting 2 live NDJSON events
        let readerTask = Task.detached(priority: .userInitiated) { () -> [String] in
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            guard fd >= 0 else { return [] }
            defer { close(fd) }
            var addr = sockaddr_un()
            addr.sun_family = sa_family_t(AF_UNIX)
            sockURL.path.withCString { p in
                withUnsafeMutableBytes(of: &addr.sun_path) {
                    $0.copyBytes(from: UnsafeRawBufferPointer(start: p, count: min(sockURL.path.utf8.count + 1, $0.count)))
                }
            }
            let connected = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            guard connected == 0 else { return [] }
            let req = Array("watch --count 2\n".utf8)
            _ = req.withUnsafeBytes { write(fd, $0.baseAddress!, req.count) }

            var buffer = Data()
            var chunk = [UInt8](repeating: 0, count: 1024)
            while true {
                let n = read(fd, &chunk, chunk.count)
                if n <= 0 { break }
                buffer.append(contentsOf: chunk[..<n])
            }
            return String(decoding: buffer, as: UTF8.self)
                .split(separator: "\n")
                .map(String.init)
        }

        // Wait briefly for subscription to attach, then emit 2 hardware events
        try await Task.sleep(nanoseconds: 100_000_000)
        model.ingest(MIDIIncoming(source: "APC64 DAW", isDAWPort: true, message: .controlPress(controlID: "play", velocity: 127)))
        model.ingest(MIDIIncoming(source: "APC64 Notes", isDAWPort: false, message: .noteOn(channel: 1, note: 60, velocity: 105)))

        let lines = await readerTask.value
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines[0].contains("PLAY pressed"))
        XCTAssertTrue(lines[1].contains("Note On C4"))
    }

    @MainActor
    func testResourceMonitorReadsLocalProcessStats() {
        let monitor = AppResourceMonitor(autoStart: false)
        monitor.sample()
        XCTAssertGreaterThan(monitor.memoryMB, 0)
        XCTAssertTrue(monitor.formattedReadout.hasPrefix("App CPU "))
        XCTAssertTrue(monitor.formattedReadout.contains("RAM "))
    }

    @MainActor
    func testRenderVisualSnapshotsWhenRequested() throws {
        guard let dir = ProcessInfo.processInfo.environment["PADCOACH_SNAPSHOT_DIR"], !dir.isEmpty else {
            return
        }
        let outputURL = URL(fileURLWithPath: dir, isDirectory: true)
        try FileManager.default.createDirectory(at: outputURL, withIntermediateDirectories: true)

        _ = NSApplication.shared
        let resources = AppResourceMonitor(autoStart: false)

        func render<V: View>(_ name: String, rootView: V, size: NSSize = NSSize(width: 952, height: 506)) throws {
            let hosting = NSHostingView(rootView: rootView)
            hosting.wantsLayer = true
            hosting.layer?.backgroundColor = NSColor.clear.cgColor
            let window = FloatingOverlayWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.contentView = hosting
            hosting.frame = NSRect(origin: .zero, size: size)
            hosting.layoutSubtreeIfNeeded()

            let scale: CGFloat = 2.0
            guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: Int(size.width * scale),
                pixelsHigh: Int(size.height * scale),
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ) else {
                XCTFail("Failed to allocate bitmap rep")
                return
            }
            rep.size = size
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            try data.write(to: outputURL.appendingPathComponent(name))
        }

        // 1. Offline neutral transparent HUD
        let offlineModel = OverlayModel(startServices: false, autoClaimDAW: true)
        try render("01-idle-floating.png", rootView: FaceplateView(model: offlineModel, resources: resources))

        // 2. Active sequence on Combo Step 2 (HOLD SHIFT + QUANTIZE + expected OLED, crisp shadow-free badges)
        let seqModel = OverlayModel(startServices: false, autoClaimDAW: true)
        seqModel.transport = MockAPC64Transport()
        seqModel.updatePorts(
            sources: ["APC64 DAW", "APC64 Notes", "APC64 MIDI", "APC64 Custom"],
            destinations: ["APC64 DAW", "APC64 Notes", "APC64 MIDI", "APC64 Custom"]
        )
        seqModel.ingest(MIDIIncoming(source: "APC64 DAW", isDAWPort: true, message: .identityReply(APC64Identity(firmware: "1.2.1.6", serial: "SN001"))))
        seqModel.ingest(MIDIIncoming(source: "APC64 DAW", isDAWPort: true, message: .padModeReport(.stepSeq)))
        seqModel.ingest(MIDIIncoming(source: "APC64 DAW", isDAWPort: true, message: .stripValue(stripIndex: 1, controlID: "strip:left:1", value14Bit: 11800)))
        _ = seqModel.handle("strip-led 2 1 21 9000")
        _ = seqModel.handle("strip-led 5 3 5 13500")
        seqModel.ingest(MIDIIncoming(source: "APC64 Notes", isDAWPort: false, message: .noteOn(channel: 1, note: 60, velocity: 112)))

        _ = seqModel.handle(#"seq start "Step Seq Beat""#)
        _ = seqModel.handle(#"seq add step-seq --text "Press Step Seq" --oled "STEP SEQ""#)
        _ = seqModel.handle(#"seq add quantize --hold shift --text "Hold Shift and press Quantize" --oled "RECORD QUANT" --expect "Quantize menu opens on display""#)
        _ = seqModel.handle(#"seq add pad:1,1 --color red --oled "STEP 1 KICK" --text "Tap Pad 1,1 to add kick" --expect "Pad turns red and plays kick""#)
        _ = seqModel.handle(#"seq add play --color green --oled "PLAYING 120" --text "Press Play to audition loop""#)
        _ = seqModel.handle("step 2")
        try render("02-sequence-combo-floating.png", rootView: FaceplateView(model: seqModel, resources: resources))

        // 3. Same floating view over a simulated studio backdrop to demonstrate true outer transparency
        let backdropView = ZStack {
            LinearGradient(
                colors: [Color(red: 0.24, green: 0.30, blue: 0.42), Color(red: 0.16, green: 0.22, blue: 0.32)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            FaceplateView(model: seqModel, resources: resources)
        }
        try render("03-floating-over-backdrop.png", rootView: backdropView)

        // 4. Sequence Step 3 (Pad expected color red + OLED preview) over backdrop
        _ = seqModel.handle("next")
        let padBackdropView = ZStack {
            LinearGradient(
                colors: [Color(red: 0.24, green: 0.30, blue: 0.42), Color(red: 0.16, green: 0.22, blue: 0.32)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            FaceplateView(model: seqModel, resources: resources)
        }
        try render("04-pad-color-floating.png", rootView: padBackdropView)

        // 5. Calibrated Note-mode live chord recognition (Cmaj7 badge + illuminated pads + exact palette strip LEDs)
        let chordTempDir = FileManager.default.temporaryDirectory.appendingPathComponent("apc64-snap-cal-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: chordTempDir) }
        let chordModel = OverlayModel(startServices: false, autoClaimDAW: false, runtimeDirectory: chordTempDir, backupsDirectory: chordTempDir)
        chordModel.transport = MockAPC64Transport()
        chordModel.updatePorts(
            sources: ["APC64 DAW", "APC64 Notes", "APC64 MIDI", "APC64 Custom"],
            destinations: ["APC64 DAW", "APC64 Notes", "APC64 MIDI", "APC64 Custom"]
        )
        chordModel.ingest(MIDIIncoming(source: "APC64 DAW", isDAWPort: true, message: .identityReply(APC64Identity(firmware: "1.2.1.6", serial: "SN001"))))
        chordModel.ingest(MIDIIncoming(source: "APC64 DAW", isDAWPort: true, message: .padModeReport(.note)))
        _ = chordModel.handle("calibrate set C2 F#5")
        _ = chordModel.handle("strip-led 1 1 cyan 11000")
        _ = chordModel.handle("strip-led 2 1 #00ff00 8400")
        _ = chordModel.handle("strip-led 5 3 magenta 13200")
        for note: UInt8 in [48, 52, 55, 59] { // Cmaj7 voiced cleanly inside bottom-left region
            chordModel.ingest(MIDIIncoming(source: "APC64 Notes", isDAWPort: false, message: .noteOn(channel: 1, note: note, velocity: 108)))
        }
        _ = chordModel.handle(#"show pad:-3,4 --color green --text "Play Cmaj7 in Note mode" --oled "CHORD CMAJ7" --expect "Matched pads light cyan; badge reads Cmaj7""#)
        let chordBackdropView = ZStack {
            LinearGradient(
                colors: [Color(red: 0.24, green: 0.30, blue: 0.42), Color(red: 0.16, green: 0.22, blue: 0.32)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            FaceplateView(model: chordModel, resources: resources)
        }
        try render("05-note-chord-calibrated.png", rootView: chordBackdropView)

        // 6. A step with a held control and two ordered presses: HOLD, then numbered arrows
        let orderModel = OverlayModel(startServices: false, autoClaimDAW: true)
        _ = orderModel.handle(#"show custom pad:3,2 --hold shift --text "Open the Global menu, then pick Standalone""#)
        try render("06-numbered-presses.png", rootView: FaceplateView(model: orderModel, resources: resources))

        // 7. The last step just pressed: drill done, the pad flashes a green check
        let doneModel = OverlayModel(startServices: false, autoClaimDAW: true)
        doneModel.transport = MockAPC64Transport()
        doneModel.updatePorts(
            sources: ["APC64 DAW", "APC64 Notes", "APC64 MIDI", "APC64 Custom"],
            destinations: ["APC64 DAW", "APC64 Notes", "APC64 MIDI", "APC64 Custom"]
        )
        _ = doneModel.handle("seq start In-key drill --auto-advance")
        _ = doneModel.handle("seq add track:8")
        doneModel.ingest(MIDIIncoming(source: "APC64 DAW", isDAWPort: true, message: .controlPress(controlID: "track:8", velocity: 127)))
        try render("07-drill-done.png", rootView: FaceplateView(model: doneModel, resources: resources))

        // 8. Device state is colour only; only the hold and the press to make have borders
        let stateModel = OverlayModel(startServices: false, autoClaimDAW: true)
        stateModel.transport = MockAPC64Transport()
        stateModel.updatePorts(
            sources: ["APC64 DAW", "APC64 Notes", "APC64 MIDI", "APC64 Custom"],
            destinations: ["APC64 DAW", "APC64 Notes", "APC64 MIDI", "APC64 Custom"]
        )
        stateModel.ingest(MIDIIncoming(source: "APC64 DAW", isDAWPort: true, message: .padModeReport(.session)))
        _ = stateModel.handle("led pad:1,1 red")
        _ = stateModel.handle("led pad:1,8 green")
        _ = stateModel.handle("led track:2 yellow")
        _ = stateModel.handle("seq start Combo")
        _ = stateModel.handle(#"seq add track:3 --hold shift --text "Hold SHIFT, press TRACK 3""#)
        stateModel.ingest(MIDIIncoming(source: "APC64 DAW", isDAWPort: true, message: .controlPress(controlID: "scene:1", velocity: 127)))
        try render("08-state-colour-only.png", rootView: FaceplateView(model: stateModel, resources: resources))
    }
}
