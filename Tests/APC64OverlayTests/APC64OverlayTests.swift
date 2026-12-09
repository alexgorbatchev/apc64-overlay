import XCTest
@testable import APC64Overlay

final class APC64OverlayTests: XCTestCase {
    func testNeutralDefaultAndAllVisibleControlIDsValidate() {
        XCTAssertEqual(Target().id, "none")
        XCTAssertTrue(ControlID.valid("step-seq")); XCTAssertTrue(ControlID.valid("play")); XCTAssertTrue(ControlID.valid("track:8")); XCTAssertTrue(ControlID.valid("pad:8,8")); XCTAssertFalse(ControlID.valid("pad:9,1")); XCTAssertTrue(ControlID.valid("scene:8")); XCTAssertFalse(ControlID.valid("scene:9")); XCTAssertTrue(ControlID.valid("strip:left:4")); XCTAssertTrue(ControlID.valid("strip:right:4")); XCTAssertFalse(ControlID.valid("strip:left:5")); XCTAssertFalse(ControlID.valid("strip:right:0")); XCTAssertTrue(ControlID.valid("track-control:8")); XCTAssertFalse(ControlID.valid("track-control:9"))
        XCTAssertEqual(FaceplateLayout.pad(0, 0), CGPoint(x: 156, y: 64)); XCTAssertEqual(FaceplateLayout.pad(7, 7).x, 413.6, accuracy: 0.001); XCTAssertEqual(FaceplateLayout.pad(7, 7).y, 321.6, accuracy: 0.001)
    }
    @MainActor func testHighlightResetsFeedbackAndStatusExposesIt() {
        let model = OverlayModelForTest(); XCTAssertEqual(model.handle("feedback done").text(), "ok"); XCTAssertEqual(model.handle("highlight play Start playback").text(), "ok"); XCTAssertTrue(model.handle("status").text().contains("Start playback")); XCTAssertTrue(model.handle("status").text().contains("Waiting for your response"))
    }
}

@MainActor final class OverlayModelForTest {
    var target = Target(); var feedback = "Waiting for your response"
    func handle(_ line: String) -> Response { switch Command.parse(line) { case .failure(let error): return .error(error.localizedDescription); case .success(.feedback(let value)): feedback = value; return .ok; case .success(.highlight(let id, let instruction)): guard ControlID.valid(id) else { return .error("unknown control ID: \(id)") }; target = Target(id: id, instruction: instruction ?? ControlID.instruction(id)); feedback = "Waiting for your response"; return .ok; case .success(.status): return .json(["target": ["id": target.id, "instruction": target.instruction], "feedback": feedback]); default: return .ok } }
}
