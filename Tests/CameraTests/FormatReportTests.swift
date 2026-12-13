import XCTest
@testable import LabCore

final class FormatReportTests: XCTestCase {
    func testFourCCOrderAndNonPrintable() {
        XCTAssertEqual(FormatReport.fourCC(0x61766331), "avc1")
        XCTAssertEqual(FormatReport.fourCC(32), "0x00000020")
    }

    func testSurfaceDepth() {
        XCTAssertEqual(FormatReport.pixel(0x34323066), "420f · 8-bit")
        XCTAssertEqual(FormatReport.pixel(0x78343230), "x420 · 10-bit")
    }

    func testUnrecognizedFormatAndEncodedDepth() {
        XCTAssertEqual(FormatReport.pixel(0x68657631), "hev1 · depth unknown")
        XCTAssertEqual(FormatReport.pixel(0x3F3F3F3F), "???? · depth unknown")
    }

    func testInvalidExposure() {
        for value in [Double.nan, .infinity, 0, -1] {
            XCTAssertEqual(FormatReport.seconds(value), "—")
        }
        XCTAssertEqual(FormatReport.seconds(1.0 / 125), "0.008 s")
    }

    func testPresetNegotiation() {
        XCTAssertEqual(NativePreset.preferred { _ in true }, .uhd)
        XCTAssertEqual(NativePreset.preferred { $0 != .uhd }, .fullHD)
        XCTAssertEqual(NativePreset.preferred { $0 == .high }, .high)
        XCTAssertNil(NativePreset.preferred { _ in false })
    }
}
