import XCTest
@testable import LabCore

final class TakePhaseTests: XCTestCase {
    func testDoubleTapAndFinalization() {
        var phase = TakePhase.idle
        XCTAssertTrue(phase.accept(.request))
        XCTAssertFalse(phase.accept(.request))
        XCTAssertFalse(phase.accept(.stop))
        XCTAssertTrue(phase.accept(.began))
        XCTAssertTrue(phase.accept(.stop))
        XCTAssertFalse(phase.accept(.stop))
        XCTAssertTrue(phase.accept(.closed))
        XCTAssertFalse(phase.accept(.request))
        XCTAssertTrue(phase.accept(.finished))
        XCTAssertEqual(phase, .idle)
    }

    func testAutomaticStopOrEarlyClosure() {
        for initial in [TakePhase.starting, .recording] {
            var phase = initial
            XCTAssertTrue(phase.accept(.closed))
            XCTAssertFalse(phase.accept(.began))
            XCTAssertEqual(phase, .inspecting)
        }
    }

    func testFailureAllowsRetry() {
        var phase = TakePhase.finishing
        XCTAssertTrue(phase.accept(.failed))
        XCTAssertFalse(phase.accept(.closed))
        XCTAssertTrue(phase.accept(.request))
    }
}
