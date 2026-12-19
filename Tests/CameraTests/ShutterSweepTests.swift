import XCTest
@testable import LabCore

final class ShutterSweepTests: XCTestCase {
    let sample = ControlValues(iso: 200, seconds: 0.02, red: 2.47, green: 1, blue: 1.41, position: 0.51)
    func limits(iso: Double = 34, minimum: Double = 0.00002, frame: Double = 1.0/30,
                focus: Bool = true, white: Bool = true) -> ControlLimits {
        ControlLimits(lowISO: iso, highISO: 3200, minimum: minimum, maximum: 1,
                      frame: frame, maxGain: 4, exposure: true, white: white, focus: focus)!
    }

    func testWholeRun() {
        var run = ShutterSweep(sample: sample, limits: limits())!
        let id = run.id
        for (index, rate) in [60, 30, 120, 250, 500, 1000, 60].enumerated() {
            let step = run.stepID
            XCTAssertEqual(run.id, id)
            XCTAssertEqual(run.index, index)
            let c = run.target
            XCTAssertEqual(c.iso, 34)
            XCTAssertEqual(c.seconds, 1.0/Double(rate))
            XCTAssertTrue(c.white && c.focus && c.exposure)
            XCTAssertEqual([c.red, c.green, c.blue, c.position], [2.47, 1, 1.41, 0.51])
            XCTAssertTrue(run.applied(step: step))
            var actual = c
            if rate == 30 { actual.seconds = 0.033011 }
            if rate == 1000 { actual.seconds = 0.000994 }
            XCTAssertTrue(run.begin(step: step, actual: actual))
            XCTAssertTrue(run.stop(step: step))
            XCTAssertTrue(run.advance(step: step, duration: 8.02, verified: true))
            XCTAssertFalse(run.advance(step: step, duration: 8, verified: true))
            XCTAssertFalse(run.applied(step: step))
        }
        XCTAssertEqual(run.stage, .done)
    }

    func testPreflightRejectsPartialCoverage() {
        for invalid in [limits(iso: 50), limits(minimum: 0.002), limits(frame: 1.0/60),
                        limits(focus: false), limits(white: false)] {
            XCTAssertNil(ShutterSweep(sample: sample, limits: invalid))
        }
        var bad = sample
        bad.position = .nan
        XCTAssertNil(ShutterSweep(sample: bad, limits: limits()))
    }

    func testRejectsOldTimersAndEarlyEvents() {
        let old = ShutterSweep(sample: sample, limits: limits())!
        var run = ShutterSweep(sample: sample, limits: limits())!
        let step = run.stepID
        XCTAssertFalse(run.applied(step: old.stepID))
        XCTAssertFalse(run.begin(step: step, actual: run.target))
        XCTAssertTrue(run.applied(step: step))
        XCTAssertFalse(run.begin(step: old.stepID, actual: run.target))
        XCTAssertFalse(run.stop(step: step))
        XCTAssertTrue(run.begin(step: step, actual: run.target))
        XCTAssertFalse(run.stop(step: old.stepID))
        XCTAssertFalse(run.advance(step: step, duration: 8, verified: true))
    }

    func testDriftAndLockLoss() {
        var run = ShutterSweep(sample: sample, limits: limits())!
        let step = run.stepID
        XCTAssertTrue(run.applied(step: step))
        var bad = run.target
        bad.iso = 35
        bad.seconds /= 2
        bad.white = false
        bad.focus = false
        XCTAssertEqual(run.issues(bad), ["ISO", "shutter", "WB", "focus"])
        XCTAssertFalse(run.begin(step: step, actual: bad))
        var first = run.target
        first.position += 0.008
        XCTAssertTrue(run.begin(step: step, actual: first))
        var changed = run.target
        changed.position -= 0.008
        XCTAssertEqual(run.issues(changed), ["focus"])
    }

    func testShortOrUnverifiedFilesStopSequence() {
        var run = ShutterSweep(sample: sample, limits: limits())!
        let step = run.stepID
        XCTAssertTrue(run.applied(step: step))
        XCTAssertTrue(run.begin(step: step, actual: run.target))
        XCTAssertTrue(run.stop(step: step))
        for duration in [0, 7, 9, Double.nan] {
            XCTAssertFalse(run.advance(step: step, duration: duration, verified: true))
        }
        XCTAssertFalse(run.advance(step: step, duration: 8, verified: false))
        XCTAssertEqual(run.index, 0)
    }
}
