import CoreGraphics
import XCTest
@testable import LaunchpadKit
@testable import OverlayCore

final class LaunchpadKitTests: XCTestCase {
    /// Every lightable index: 64 pads, the top row with the logo, both side columns and both bottom rows.
    private var allIndices: [UInt8] {
        var indices: [UInt8] = []
        for row in 1...8 { for col in 1...8 { indices.append(UInt8(10 * row + col)) } }
        indices += Array(90...99) + (1...8).map { UInt8(10 * $0) } + (1...8).map { UInt8(10 * $0 + 9) }
        indices += Array(101...108) + Array(1...8)
        return indices
    }

    func testControlMapRoundTripsAll106Indices() throws {
        XCTAssertEqual(Set(allIndices).count, 106)
        for index in allIndices {
            let id = try XCTUnwrap(LaunchpadControls.controlID(forIndex: index), "index \(index)")
            XCTAssertEqual(LaunchpadControls.index(for: id), index, id)
        }
        XCTAssertEqual(LaunchpadControls.controlID(forIndex: 11), "pad:8,1", "bottom-left pad")
        XCTAssertEqual(LaunchpadControls.controlID(forIndex: 88), "pad:1,8", "top-right pad")
        XCTAssertEqual(LaunchpadControls.controlID(forIndex: 89), "scene:1", "top scene button")
        XCTAssertEqual(LaunchpadControls.controlID(forIndex: 19), "scene:8")
        XCTAssertEqual(LaunchpadControls.controlID(forIndex: 90), "shift")
        XCTAssertEqual(LaunchpadControls.controlID(forIndex: 99), "logo")
        XCTAssertEqual(LaunchpadControls.controlID(forIndex: 80), "up")
        XCTAssertEqual(LaunchpadControls.controlID(forIndex: 10), "record")
        XCTAssertEqual(LaunchpadControls.controlID(forIndex: 101), "track:1")
        XCTAssertEqual(LaunchpadControls.controlID(forIndex: 8), "track-control:8")
        XCTAssertNil(LaunchpadControls.controlID(forIndex: 0))
        XCTAssertNil(LaunchpadControls.controlID(forIndex: 100))
        XCTAssertNil(LaunchpadControls.index(for: "setup"), "Setup has no MIDI index")
        XCTAssertTrue(LaunchpadControls.isPad("pad:-1,1"))
        XCTAssertFalse(LaunchpadControls.isPad("play"))
    }

    func testNormalizationAliasesAndNames() {
        XCTAssertEqual(LaunchpadControls.normalize("pad:-1,1"), "pad:8,1")
        XCTAssertEqual(LaunchpadControls.normalize("PAD:2,3"), "pad:2,3")
        XCTAssertEqual(LaunchpadControls.normalize("quantize"), "quantise")
        XCTAssertEqual(LaunchpadControls.normalize("step-seq"), "sequencer")
        XCTAssertEqual(LaunchpadControls.normalize("project"), "projects")
        XCTAssertEqual(LaunchpadControls.normalize("none"), "none")
        XCTAssertEqual(LaunchpadControls.normalize("setup"), "setup")
        for bad in ["pad:9,1", "pad:0,1", "pad:1", "scene:9", "track:0", "volume", "oled"] {
            XCTAssertNil(LaunchpadControls.normalize(bad), bad)
        }
        XCTAssertEqual(LaunchpadControls.displayName(for: "pad:-1,-1"), "PAD 8,8")
        XCTAssertEqual(LaunchpadControls.displayName(for: "fixed-length"), "FIXED LENGTH")
        XCTAssertEqual(LaunchpadControls.displayName(for: "scene:3"), "SCENE 3")
        XCTAssertEqual(LaunchpadControls.displayName(for: "track:2"), "TRACK 2")
        XCTAssertEqual(LaunchpadControls.displayName(for: "track-control:4"), "VOLUME")
        XCTAssertEqual(LaunchpadControls.displayName(for: "setup"), "SETUP")
        XCTAssertNil(LaunchpadControls.displayName(for: "bogus"))

        let catalog = LaunchpadCatalog()
        XCTAssertEqual(catalog.instruction(for: "pad:1,1"), "Press the highlighted pad")
        XCTAssertEqual(catalog.instruction(for: "sequencer"), "Press SEQUENCER")
        XCTAssertEqual(catalog.instruction(for: "none"), "No control selected")
        XCTAssertEqual(catalog.rgb(forColor: "red"), LaunchpadPalette.rgb(for: 5))
        XCTAssertNil(catalog.rgb(forColor: "nope"))
    }

    func testDecodingInputLayoutAndIdentity() {
        XCTAssertEqual(LaunchpadProtocol.decode([0x90, 11, 100]), .noteOn(channel: 1, note: 11, velocity: 100))
        XCTAssertEqual(LaunchpadProtocol.decode([0x90, 11, 0]), .noteOff(channel: 1, note: 11), "note on with velocity 0 is a release")
        XCTAssertEqual(LaunchpadProtocol.decode([0x80, 11, 0]), .noteOff(channel: 1, note: 11))
        XCTAssertEqual(LaunchpadProtocol.decode([0xB0, 93, 127]), .controlChange(channel: 1, controller: 93, value: 127))
        XCTAssertEqual(LaunchpadProtocol.decode([0xA0, 11, 64]), .polyAftertouch(channel: 1, note: 11, pressure: 64))
        XCTAssertEqual(LaunchpadProtocol.decode([0xD0, 70]), .channelPressure(channel: 1, pressure: 70))
        XCTAssertNil(LaunchpadProtocol.decode([0xC0, 1]))
        XCTAssertNil(LaunchpadProtocol.decode([]))

        XCTAssertEqual(LaunchpadProtocol.decode([0xF0, 0x00, 0x20, 0x29, 0x02, 0x0E, 0x00, 0x04, 0x00, 0x00, 0xF7]), .layout(.note, page: 0))
        XCTAssertEqual(LaunchpadProtocol.decode([0xF0, 0x00, 0x20, 0x29, 0x02, 0x0E, 0x00, 0x03, 0x05, 0x00, 0xF7]), .layout(.custom, page: 5))
        XCTAssertEqual(LaunchpadProtocol.decode([0xF0, 0x00, 0x20, 0x29, 0x02, 0x0E, 0x00, 0x11, 0xF7]), .layout(.programmer, page: 0), "short report without page")
        XCTAssertEqual(
            LaunchpadProtocol.decode([0xF0, 0x7E, 0x00, 0x06, 0x02, 0x00, 0x20, 0x29, 0x13, 0x01, 0x00, 0x00, 0x00, 0x04, 0x05, 0x08, 0xF7]),
            .identity(firmware: "0458", bootloader: false)
        )
        XCTAssertEqual(
            LaunchpadProtocol.decode([0xF0, 0x7E, 0x00, 0x06, 0x02, 0x00, 0x20, 0x29, 0x13, 0x11, 0x00, 0x00, 0x00, 0x01, 0x02, 0x01, 0xF7]),
            .identity(firmware: "0121", bootloader: true)
        )
        let unknown: [UInt8] = [0xF0, 0x00, 0x20, 0x29, 0x02, 0x0E, 0x00, 0x7F, 0xF7]
        XCTAssertEqual(LaunchpadProtocol.decode(unknown), .sysEx(unknown))
    }

    func testOutgoingMessages() {
        XCTAssertEqual(LaunchpadProtocol.dawMode(true), [0xF0, 0x00, 0x20, 0x29, 0x02, 0x0E, 0x10, 0x01, 0xF7])
        XCTAssertEqual(LaunchpadProtocol.dawMode(false), [0xF0, 0x00, 0x20, 0x29, 0x02, 0x0E, 0x10, 0x00, 0xF7])
        XCTAssertEqual(LaunchpadProtocol.programmerMode(true), [0xF0, 0x00, 0x20, 0x29, 0x02, 0x0E, 0x0E, 0x01, 0xF7])
        XCTAssertEqual(LaunchpadProtocol.selectLayout(.custom, page: 2), [0xF0, 0x00, 0x20, 0x29, 0x02, 0x0E, 0x00, 0x03, 0x02, 0x00, 0xF7])
        XCTAssertEqual(LaunchpadProtocol.layoutRequest, [0xF0, 0x00, 0x20, 0x29, 0x02, 0x0E, 0x00, 0xF7])
        // Programmer's Reference p8: `90 0B 05` lights the bottom-left pad red.
        XCTAssertEqual(LaunchpadProtocol.paletteLight(index: 11, isPad: true, color: 5, behavior: .steady), [0x90, 0x0B, 0x05])
        XCTAssertEqual(LaunchpadProtocol.paletteLight(index: 93, isPad: false, color: 21, behavior: .pulse), [0xB2, 93, 21])
        XCTAssertEqual(LaunchpadProtocol.paletteLight(index: 11, isPad: true, color: 13, behavior: .flash), [0x91, 0x0B, 0x0D])
        XCTAssertEqual(
            LaunchpadProtocol.rgbLights([(index: 11, rgb: [255, 128, 0]), (index: 12, rgb: [0, 0, 254])]),
            [0xF0, 0x00, 0x20, 0x29, 0x02, 0x0E, 0x03, 0x03, 11, 127, 64, 0, 0x03, 12, 0, 0, 127, 0xF7]
        )
        XCTAssertEqual(LaunchpadLightBehavior.parse("pulse"), .pulse)
        XCTAssertEqual(LaunchpadLightBehavior.parse("1"), .flash)
        XCTAssertNil(LaunchpadLightBehavior.parse("strobe"))
    }

    func testLayoutsNamesAndModeButtons() {
        XCTAssertEqual(LaunchpadLayout.allCases.count, 20)
        XCTAssertEqual(Set(LaunchpadLayout.allCases.map(\.cliName)).count, 20, "names are unique")
        for layout in LaunchpadLayout.allCases {
            XCTAssertEqual(LaunchpadLayout.parse(layout.cliName), layout)
        }
        XCTAssertEqual(LaunchpadLayout.sequencerSteps.modeButton, "sequencer")
        XCTAssertEqual(LaunchpadLayout.sequencerProjects.modeButton, "projects")
        XCTAssertEqual(LaunchpadLayout.fader.modeButton, "session")
        XCTAssertNil(LaunchpadLayout.programmer.modeButton)
        XCTAssertTrue(LaunchpadLayout.programmer.padsReportPositions)
        XCTAssertTrue(LaunchpadLayout.session.padsReportPositions)
        XCTAssertFalse(LaunchpadLayout.note.padsReportPositions)
    }

    func testPaletteParsing() {
        XCTAssertEqual(LaunchpadPalette.rgb(for: 0), [0, 0, 0], "index 0 is off")
        XCTAssertEqual(LaunchpadPalette.rgb(for: 5), [0xFF, 0x61, 0x61])
        XCTAssertEqual(LaunchpadPalette.rgb(for: 200), LaunchpadPalette.rgb(for: 127), "clamped")
        XCTAssertEqual(LaunchpadPalette.parseIndex("red"), 5)
        XCTAssertEqual(LaunchpadPalette.parseIndex("Dim White"), 1)
        XCTAssertEqual(LaunchpadPalette.parseIndex("127"), 127)
        XCTAssertNil(LaunchpadPalette.parseIndex("128"))
        XCTAssertEqual(LaunchpadPalette.parseIndex("#FF6161"), 5, "nearest entry")
        XCTAssertEqual(LaunchpadPalette.parseIndex("#000000"), 0)
        XCTAssertNil(LaunchpadPalette.parseIndex("#GGGGGG"))
        XCTAssertEqual(LaunchpadPalette.parseRGBBytes("#123456"), [0x12, 0x34, 0x56], "hex is exact")
        XCTAssertEqual(LaunchpadPalette.parseRGBBytes("blue"), LaunchpadPalette.rgb(for: 45))
    }

    func testFaceplateCoversEveryControlWithoutOverlap() throws {
        let faceplate = LaunchpadFaceplate.shared
        XCTAssertEqual(faceplate.controls.count, 107, "106 indexed controls plus Setup")
        XCTAssertEqual(faceplate.aspectRatio, 1)
        let bounds = CGRect(origin: .zero, size: faceplate.canvasSize)
        for index in allIndices {
            let id = try XCTUnwrap(LaunchpadControls.controlID(forIndex: index))
            XCTAssertNotNil(faceplate.control(for: id), "geometry for \(id)")
        }
        XCTAssertNotNil(faceplate.control(for: "quantize"), "aliases resolve")
        XCTAssertNotNil(faceplate.control(for: "setup"))
        for control in faceplate.controls {
            XCTAssertTrue(bounds.contains(control.rect), "\(control.id) inside the panel")
            XCTAssertNotNil(LaunchpadControls.normalize(control.id), "\(control.id) is a known ID")
        }
        let controls = faceplate.controls
        for i in controls.indices {
            for j in controls.indices where j > i {
                XCTAssertFalse(controls[i].rect.intersects(controls[j].rect), "\(controls[i].id) overlaps \(controls[j].id)")
            }
        }
        // Pads sit on a 24 mm pitch, rows top to bottom.
        let topLeft = try XCTUnwrap(faceplate.control(for: "pad:1,1")).rect
        let below = try XCTUnwrap(faceplate.control(for: "pad:2,1")).rect
        XCTAssertEqual(below.minY - topLeft.minY, 24, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(faceplate.control(for: "pad:4,4")).shape, .chamferedPad(.bottomRight))
    }

    func testOutlineShapesDrawInsideTheirControl() {
        let rect = CGRect(x: 10, y: 20, width: 30, height: 30)
        let kinds: [ControlShape] = [
            .rect, .circle, .roundedRect(cornerRadius: 2),
            .chamferedPad(.topLeft), .chamferedPad(.topRight), .chamferedPad(.bottomLeft), .chamferedPad(.bottomRight),
            .cursor(.left), .cursor(.right), .cursor(.up), .cursor(.down),
        ]
        for kind in kinds {
            let path = ControlOutlineShape(kind: kind, scale: 1).path(in: rect)
            XCTAssertFalse(path.isEmpty, "\(kind)")
            XCTAssertTrue(rect.insetBy(dx: -0.01, dy: -0.01).contains(path.boundingRect), "\(kind) stays inside its control")
        }
        // A chamfered pad cuts the named corner: its corner point is outside the outline.
        XCTAssertFalse(ControlOutlineShape(kind: .chamferedPad(.bottomRight), scale: 1).path(in: rect).contains(CGPoint(x: 39.5, y: 49.5)))
        XCTAssertTrue(ControlOutlineShape(kind: .chamferedPad(.bottomRight), scale: 1).path(in: rect).contains(CGPoint(x: 10.5 + 2, y: 49)))
        XCTAssertEqual(PointerSide.above.symbol, "↓")
        XCTAssertEqual(PointerSide.right.symbol, "←")
    }

    func testDevicePortsAndGuide() {
        let ports = LaunchpadDevice.portSelection
        XCTAssertTrue(ports.belongsToDevice("LPProMK3 MIDI"))
        XCTAssertTrue(ports.belongsToDevice("Launchpad Pro MK3 LPProMK3 DAW"))
        XCTAssertFalse(ports.belongsToDevice("APC64 DAW"))
        XCTAssertTrue(ports.isPrimary("LPProMK3 DAW"))
        XCTAssertFalse(ports.isPrimary("LPProMK3 MIDI"))
        XCTAssertEqual(LaunchpadDevice.decode([0x90, 11, 1]), .noteOn(channel: 1, note: 11, velocity: 1))
        XCTAssertEqual(LaunchpadDevice.userGuide.sha256.count, 64)
        XCTAssertEqual(LaunchpadDevice.faceplate.controls.count, 107)
        XCTAssertEqual(LaunchpadDevice.catalog.normalize("pad:-1,-1"), "pad:8,8")
    }
}
