import Foundation

/// Counts only matching live buffers. The movie is measured separately.
struct HLGExperiment {
    static let samples = 12
    static let pixel: UInt32 = 0x78343230 // x420
    static let label = "4K30 HLG"

    static func matches(width: Int, height: Int, pixel: UInt32) -> Bool {
        width == 3840 && height == 2160 && pixel == Self.pixel
    }

    private(set) var count = 0
    private(set) var tagged = 0
    private(set) var first = 0.0
    private(set) var last = 0.0
    private(set) var maxGap = 0.0
    private(set) var failure: String?
    var passed: Bool { count == Self.samples && failure == nil }

    mutating func accept(width: Int, height: Int, pixel: UInt32, time: Double, hlgTags: Bool) {
        guard failure == nil, !passed else { return }
        guard Self.matches(width: width, height: height, pixel: pixel) else {
            failure = "Unexpected buffer · \(width) × \(height) · \(FormatReport.pixel(pixel))"
            return
        }
        guard time.isFinite, count == 0 || time > last else {
            failure = "Invalid or non-increasing frame timestamp"
            return
        }
        if count == 0 { first = time } else { maxGap = max(maxGap, time - last) }
        last = time
        count += 1
        if hlgTags { tagged += 1 }
    }

    var summary: String {
        let timing = String(format: "%.6f–%.6f s · max gap %.2f ms", first, last, maxGap * 1000)
        return """
        UHD x420 samples · \(count)/\(Self.samples)
        HLG BT.2020 tags · \(tagged)/\(Self.samples)
        PTS · \(timing)
        """
    }

    // HEVCDecoderConfigurationRecord, ISO 14496-15. Never infer depth from the codec name.
    static func hevcDepth(_ record: Data?) -> Int? {
        guard let record, record.count >= 23 else { return nil }
        let bytes = Array(record.prefix(23))
        guard bytes[0] == 1, bytes[17] & 0xf8 == 0xf8, bytes[18] & 0xf8 == 0xf8,
              bytes[17] == bytes[18] else { return nil }
        return 8 + Int(bytes[17] & 7)
    }
}
