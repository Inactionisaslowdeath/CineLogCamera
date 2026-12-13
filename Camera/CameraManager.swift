import AVFoundation
import SwiftUI

@MainActor
final class CameraManager: ObservableObject {
    @Published private(set) var state = CameraState()
    @Published private(set) var battery = "—"
    @Published private(set) var storage = "—"
    let capture = CameraSession()
    private var requesting = false
    private var active = false
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    init() {
        capture.onChange = { [weak self] snapshot in
            DispatchQueue.main.async {
                self?.state = snapshot
                if snapshot.phase == .idle { self?.endBackgroundTask() }
            }
        }
    }

    private func permission(_ type: AVMediaType) async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: type) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: type)
        default: return false
        }
    }

    func start(retry: Bool = false) {
        guard !requesting, !active || retry else { return }
        active = true
        requesting = true
        UIDevice.current.isBatteryMonitoringEnabled = true
        Task {
            let camera = await permission(.video)
            var mic = false
            if camera { mic = await permission(.audio) }
            requesting = false
            guard active else { return }
            capture.activate(camera: camera, audio: mic)
            tick()
        }
    }

    func pause() {
        active = false
        if state.phase != .idle && backgroundTask == .invalid {
            backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Close reference movie") {
                Task { @MainActor [weak self] in self?.endBackgroundTask() }
            }
        }
        capture.deactivate()
        UIDevice.current.isBatteryMonitoringEnabled = false
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    func tick() {
        guard active else { return }
        capture.updateMeters()
        let level = UIDevice.current.batteryLevel
        battery = level < 0 ? "—" : "\(Int((level * 100).rounded()))%"
        let home = URL(fileURLWithPath: NSHomeDirectory())
        if let values = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let bytes = values.volumeAvailableCapacityForImportantUsage {
            storage = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        } else { storage = "—" }
    }
}
