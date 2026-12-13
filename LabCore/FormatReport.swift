import Foundation

enum FormatReport {
    static func fourCC(_ code: UInt32) -> String {
        let bytes = (0..<4).map { UInt8(truncatingIfNeeded: code >> (24 - 8 * $0)) }
        guard bytes.allSatisfy({ (32...126).contains($0) }) else {
            return String(format: "0x%08X", code)
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    // Component depth of this surface only. Codec tags do not declare sensor precision.
    static func pixel(_ code: UInt32) -> String {
        let tag = fourCC(code)
        switch tag {
        case "420f", "420v", "BGRA", "2vuy", "yuvs": return "\(tag) · 8-bit"
        case "x420", "xf20", "x422", "xf22", "x444", "xf44": return "\(tag) · 10-bit"
        default: return "\(tag) · depth unknown"
        }
    }

    static func seconds(_ value: Double) -> String {
        guard value.isFinite, value > 0 else { return "—" }
        return String(format: "%.6g s", value)
    }
}

enum NativePreset: String, CaseIterable {
    case uhd = "4K UHD"
    case fullHD = "1080p"
    case hd = "720p"
    case high = "System high"

    static func preferred(supported: (NativePreset) -> Bool) -> NativePreset? {
        allCases.first(where: supported)
    }
}

enum TakePhase: Equatable {
    case idle, starting, recording, finishing, inspecting

    enum Event { case request, began, stop, closed, finished, failed }

    /// Reject duplicate taps and late callbacks while a file is closing.
    mutating func accept(_ event: Event) -> Bool {
        switch (self, event) {
        case (.idle, .request): self = .starting
        case (.starting, .began): self = .recording
        case (.recording, .stop): self = .finishing
        case (.starting, .closed), (.recording, .closed), (.finishing, .closed): self = .inspecting
        case (.inspecting, .finished), (_, .failed): self = .idle
        default: return false
        }
        return true
    }
}
