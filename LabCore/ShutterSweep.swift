import Foundation

/// Owned by the capture queue. A fresh step ID fences timers from previous takes and runs.
struct ShutterSweep {
    static let rates = [60, 30, 120, 250, 500, 1000, 60]
    static let settleSeconds = 2
    static let clipSeconds = 8
    enum Stage: String {
        case applying = "Applying", settling = "Settling", capturing = "Capture", saving = "Saving", done = "Complete"
    }

    let id = UUID()
    private(set) var stepID = UUID()
    private(set) var index = 0
    private(set) var stage = Stage.applying
    private let locks: ControlValues
    private var firstMeasured: ControlValues?

    init?(sample: ControlValues, limits: ControlLimits) {
        var c = sample
        c.exposure = true
        c.white = true
        c.focus = true
        c.iso = 34
        c.seconds = 1.0/60
        guard limits.accepts(c) else { return nil }
        locks = c.normalized
        for rate in Self.rates {
            c.seconds = 1.0/Double(rate)
            guard limits.accepts(c) else { return nil }
        }
    }

    var target: ControlValues {
        var c = locks
        c.seconds = 1.0/Double(Self.rates[index])
        return c
    }
    var label: String { "\(index + 1)/\(Self.rates.count) · 1/\(Self.rates[index]) s" }
    var tag: String { "Shutter sweep · \(id.uuidString) · \(label) · ISO 34" }
    var last: Bool { index == Self.rates.count - 1 }

    func issues(_ actual: ControlValues) -> [String] {
        var result = actual.issues(comparedTo: target)
        if var first = firstMeasured {
            first.seconds = target.seconds
            for issue in actual.issues(comparedTo: first) where !result.contains(issue) {
                result.append(issue)
            }
        }
        return result
    }

    mutating func applied(step: UUID) -> Bool {
        guard stepID == step, stage == .applying else { return false }
        stage = .settling
        return true
    }

    mutating func begin(step: UUID, actual: ControlValues) -> Bool {
        guard stepID == step, stage == .settling, issues(actual).isEmpty else { return false }
        if firstMeasured == nil { firstMeasured = actual }
        stage = .capturing
        return true
    }

    mutating func stop(step: UUID) -> Bool {
        guard stepID == step, stage == .capturing else { return false }
        stage = .saving
        return true
    }

    mutating func advance(step: UUID, duration: Double, verified: Bool) -> Bool {
        guard stepID == step, stage == .saving, verified,
              abs(duration - Double(Self.clipSeconds)) <= 0.5 else { return false }
        if last {
            stage = .done
        } else {
            index += 1
            stepID = UUID()
            stage = .applying
        }
        return true
    }
}
