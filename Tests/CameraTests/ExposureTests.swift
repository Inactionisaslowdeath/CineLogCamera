import XCTest
@testable import LabCore

final class ExposureTests: XCTestCase {
    let limits = ControlLimits(lowISO: 34, highISO: 3264, minimum: 0.000019, maximum: 1,
                               frame: 1.0/30, maxGain: 4, exposure: true, white: true, focus: true)!
    let locked = ControlValues(iso: 34, seconds: 1.0/60, red: 2, green: 1, blue: 1.5,
                               position: 0.6, exposure: true, white: true, focus: true)

    func testFrameCeilingAndRounding() {
        XCTAssertEqual(limits.seconds.upperBound, 1.0/30)
        var v = locked
        v.seconds = 1.0/24
        XCTAssertFalse(limits.accepts(v))
        XCTAssertTrue(limits.accepts(limits.draft(v)))
        v.iso = .nan
        XCTAssertEqual(limits.draft(v).iso, 34)
    }

    func testInvalidAndUnsupported() {
        XCTAssertNil(ControlLimits(lowISO: 0, highISO: 20, minimum: 0.01, maximum: 1,
                                  frame: .nan, maxGain: 2, exposure: true, white: true, focus: true))
        let fixed = ControlLimits(lowISO: 34, highISO: 100, minimum: 0.001, maximum: 1,
                                  frame: 1.0/30, maxGain: 4, exposure: true, white: true, focus: false)!
        XCTAssertFalse(fixed.accepts(locked))
        XCTAssertTrue(fixed.accepts(ControlValues()))
        XCTAssertFalse(fixed.draft(locked).focus)
    }

    func testOutOfRange() {
        for key in [\ControlValues.iso, \.seconds, \.position, \.red, \.green, \.blue] {
            var v = locked
            v[keyPath: key] = .infinity
            XCTAssertFalse(limits.accepts(v))
            v[keyPath: key] = -1
            XCTAssertFalse(limits.accepts(v))
        }
    }

    func testNormalizeGains() {
        var v = locked
        v.red = 4
        v.green = 2
        v.blue = 3
        XCTAssertEqual(v.normalized.columns, locked.columns)
    }

    func testDriftAndAuto() {
        var v = locked
        v.iso *= 1.01
        XCTAssertTrue(v.issues(comparedTo: locked).isEmpty)
        v.seconds *= 1.02
        v.white = false
        v.position += 0.02
        XCTAssertEqual(v.issues(comparedTo: locked), ["shutter", "WB", "focus"])
        XCTAssertTrue(v.issues(comparedTo: ControlValues()).isEmpty)
    }

    func testTraceRowsAndWarnings() {
        var log = ExposureTrace(requested: locked)
        for i in 0..<3 {
            var sample = locked
            if i == 1 { sample.iso = 50 }
            log.append(event: ["start", "sample", "end"][i], host: 37+Double(i)/2, date: Date(),
                       movie: .nan, actual: sample, minFrame: 1.0/30, maxFrame: 1.0/30,
                       stabilization: 0, thermal: 0, formatOK: true)
        }
        XCTAssertEqual(log.warnings, ["ISO"])
        XCTAssertEqual(log.csv.split(separator: "\n").count, 4)
        XCTAssertTrue(log.rows[1].hasPrefix("sample,0.5,"))
        for row in log.rows {
            XCTAssertEqual(row.components(separatedBy: ",").count, ExposureTrace.header.components(separatedBy: ",").count)
        }
    }
}
