import Foundation

struct ControlLimits {
    let iso: ClosedRange<Double>
    let seconds: ClosedRange<Double>
    let maxGain: Double
    let exposure, white, focus: Bool

    init?(lowISO: Double, highISO: Double, minimum: Double, maximum: Double,
          frame: Double, maxGain: Double, exposure: Bool, white: Bool, focus: Bool) {
        guard [lowISO, highISO, minimum, maximum, frame, maxGain].allSatisfy({ $0.isFinite && $0 > 0 }),
              lowISO <= highISO, minimum <= min(maximum, frame), maxGain >= 1 else { return nil }
        iso = lowISO...highISO
        seconds = minimum...min(maximum, frame)
        self.maxGain = maxGain
        self.exposure = exposure && highISO > lowISO && seconds.upperBound > minimum
        self.white = white && maxGain > 1
        self.focus = focus
    }

    func accepts(_ c: ControlValues) -> Bool {
        (!c.exposure || (exposure && iso.contains(c.iso) && seconds.contains(c.seconds))) &&
        (!c.white || (white && [c.red, c.green, c.blue].allSatisfy { (1...maxGain).contains($0) })) &&
        (!c.focus || (focus && (0...1).contains(c.position)))
    }

    func draft(_ sample: ControlValues) -> ControlValues {
        func bound(_ x: Double, _ range: ClosedRange<Double>) -> Double {
            x.isFinite ? min(range.upperBound, max(range.lowerBound, x)) : range.lowerBound
        }
        var c = sample
        c.iso = bound(c.iso, iso)
        c.seconds = bound(c.seconds, seconds)
        c.red = bound(c.red, 1...maxGain)
        c.green = bound(c.green, 1...maxGain)
        c.blue = bound(c.blue, 1...maxGain)
        c.position = bound(c.position, 0...1)
        c.exposure = c.exposure && exposure
        c.white = c.white && white
        c.focus = c.focus && focus
        return c
    }
}

struct ControlValues {
    var iso = 100.0, seconds = 1.0 / 60
    var red = 1.0, green = 1.0, blue = 1.0
    var position = 0.5
    var exposure = false, white = false, focus = false

    var manual: Bool { exposure || white || focus }
    var summary: String {
        let labels = [exposure ? "ISO + shutter" : nil, white ? "WB" : nil, focus ? "Focus" : nil]
        return manual ? labels.compactMap { $0 }.joined(separator: " · ") : "Auto"
    }

    var normalized: Self {
        var c = self
        let lowest = min(red, green, blue)
        if lowest >= 1 { c.red /= lowest; c.green /= lowest; c.blue /= lowest }
        return c
    }

    // Compare lock state and measurements. Camera hardware may quantize requests.
    func issues(comparedTo target: Self) -> [String] {
        func off(_ a: Double, _ b: Double) -> Bool {
            !a.isFinite || !b.isFinite || b <= 0 || abs(a-b) > 0.010001*b
        }
        var failures = [String]()
        if target.exposure {
            if !exposure { failures.append("AE") }
            if off(iso, target.iso) { failures.append("ISO") }
            if off(seconds, target.seconds) { failures.append("shutter") }
        }
        if target.white && (!white || off(red, target.red) || off(green, target.green) || off(blue, target.blue)) {
            failures.append("WB")
        }
        if target.focus && (!focus || !position.isFinite || abs(position-target.position) > 0.010001) {
            failures.append("focus")
        }
        return failures
    }

    var columns: [String] {
        [iso, seconds, red, green, blue, position].map { String($0) }
    }
}

struct ExposureTrace {
    let requested: ControlValues
    private(set) var rows = [String]()
    private(set) var warnings = Set<String>()
    private var baseline: ControlValues?
    private var origin: Double?

    init(requested: ControlValues) { self.requested = requested }

    static let header = [
        "event", "elapsed_s", "unix_s", "movie_s", "iso", "shutter_s", "red", "green", "blue",
        "lens_position", "exposure", "wb", "focus", "min_frame_s", "max_frame_s", "stabilization",
        "thermal", "requested_iso", "requested_shutter_s", "requested_red", "requested_green",
        "requested_blue", "requested_position", "issues"
    ].joined(separator: ",")

    mutating func append(event: String, host: Double, date: Date, movie: Double, actual: ControlValues,
                         minFrame: Double, maxFrame: Double, stabilization: Int, thermal: Int, formatOK: Bool) {
        if origin == nil { origin = host }
        if baseline == nil {
            var first = actual
            first.exposure = requested.exposure
            first.white = requested.white
            first.focus = requested.focus
            baseline = first
        }
        var issues = actual.issues(comparedTo: baseline ?? requested)
        if !formatOK { issues.append("format") }
        if thermal >= 2 { issues.append("thermal") }
        warnings.formUnion(issues)
        var row = [event, String(host - (origin ?? host)), String(date.timeIntervalSince1970),
                   movie.isFinite ? String(movie) : ""]
        row += actual.columns
        row += [actual.exposure ? "custom" : "other", actual.white ? "locked" : "other",
                actual.focus ? "locked" : "other", String(minFrame), String(maxFrame),
                String(stabilization), String(thermal)]
        let enabled = [requested.exposure, requested.exposure, requested.white, requested.white,
                       requested.white, requested.focus]
        row += zip(enabled, requested.columns).map { $0.0 ? $0.1 : "" }
        row.append(issues.joined(separator: "|"))
        rows.append(row.joined(separator: ","))
    }

    var csv: String { ([Self.header] + rows).joined(separator: "\n") + "\n" }
    var summary: String {
        let result = warnings.isEmpty ? "no sampled drift" : "check " + warnings.sorted().joined(separator: ", ")
        return "\(rows.count) samples · \(requested.manual ? result : "automatic")"
    }
}
