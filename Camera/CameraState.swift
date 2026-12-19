import Foundation

struct CameraState {
    var hlg = false
    var lenses: [Lens] = []
    var selectedID: String?
    var capabilities: CameraCapabilities?
    var telemetry = ""
    var limits: ControlLimits?
    var actual = ControlValues()
    var requested = ControlValues()
    var applying = false
    var sweep: ShutterSweep?
    var sweeping: Bool { sweep != nil }
    var controlError: String?
    var lockNote = ""
    var probe = "Waiting for a live frame"
    var configuration = ""
    var microphone = false
    var ready = false
    var message = "Preparing camera"
    var permissionBlocked = false
    var phase: TakePhase = .idle
    var startTime: Date?
    var clip: RecordingReport?
    var notice: String?

    var lensName: String { lenses.first { $0.id == selectedID }?.name ?? "Camera" }

    var report: String {
        guard let capabilities else { return message }
        let list = capabilities.formats.enumerated().map { index, description in
            "#\(index + 1)  \(description)"
        }
        return """
        CineLog Camera Lab · \(ProcessInfo.processInfo.operatingSystemVersionString)
        Capture mode · \(hlg ? HLGExperiment.label : "Native reference")
        Discovered · \(lenses.map(\.name).joined(separator: ", "))
        \(lensName) · \(capabilities.name)
        \(capabilities.controls)

        Live data output probe
        \(probe)

        Native movie path
        \(configuration)
        Camera readout at report time
        \(telemetry)
        Controls · \(requested.summary) · \(lockNote)
        Measured WB gains · \(actual.red), \(actual.green), \(actual.blue)
        Measured lens position · \(actual.position)

        Device formats (\(list.count))
        \(list.joined(separator: "\n\n"))
        """
    }
}
