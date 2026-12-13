import XCTest
@testable import LabCore

final class HLGExperimentTests: XCTestCase {
    func testOnlyUHDX420Qualifies() {
        XCTAssertTrue(HLGExperiment.matches(width: 3840, height: 2160, pixel: 0x78343230))
        XCTAssertFalse(HLGExperiment.matches(width: 3840, height: 2160, pixel: 0x34323076))
        XCTAssertFalse(HLGExperiment.matches(width: 1920, height: 1080, pixel: 0x78343230))
    }

    func testSurfaceAndTagsAreSeparateMeasurements() {
        var p = HLGExperiment()
        for i in 0..<12 {
            XCTAssertFalse(p.passed)
            p.accept(width: 3840, height: 2160, pixel: HLGExperiment.pixel, time: Double(i)/30, hlgTags: i != 3)
        }
        XCTAssertTrue(p.passed)
        XCTAssertEqual(p.tagged, 11)
        XCTAssertEqual(p.maxGap, 1.0/30, accuracy: 0.0001)
    }

    func testFallbackOrBrokenTimestampsFail() {
        for (pixel, time) in [(HLGExperiment.pixel, 0.0), (HLGExperiment.pixel, .nan), (UInt32(0x34323076), 1.0)] {
            var p = HLGExperiment()
            p.accept(width: 3840, height: 2160, pixel: HLGExperiment.pixel, time: 0, hlgTags: true)
            p.accept(width: 3840, height: 2160, pixel: pixel, time: time, hlgTags: true)
            XCTAssertNotNil(p.failure)
            XCTAssertFalse(p.passed)
        }
    }

    func testHEVCConfigurationDepth() {
        var record = Data(repeating: 0, count: 23)
        record[0] = 1
        XCTAssertNil(HLGExperiment.hevcDepth(nil))
        XCTAssertNil(HLGExperiment.hevcDepth(record))
        record[17] = 0xf8
        record[18] = 0xf8
        XCTAssertEqual(HLGExperiment.hevcDepth(record), 8)
        record[17] = 0xfa
        XCTAssertNil(HLGExperiment.hevcDepth(record))
        record[18] = 0xfa
        XCTAssertEqual(HLGExperiment.hevcDepth(record), 10)
        XCTAssertNil(HLGExperiment.hevcDepth(record.prefix(20)))
    }
}
