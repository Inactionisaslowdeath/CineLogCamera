import AVFoundation
import Foundation

extension NativePreset {
    var value: AVCaptureSession.Preset {
        switch self {
        case .uhd: return .hd4K3840x2160
        case .fullHD: return .hd1920x1080
        case .hd: return .hd1280x720
        case .high: return .high
        }
    }
}

// All mutable capture state and session changes run on queue, including sample callbacks.
final class CameraSession: NSObject {
    let session = AVCaptureSession()
    var onChange: ((CameraState) -> Void)?
    private let queue = DispatchQueue(label: "cinelog.capture", qos: .userInitiated)
    private var state = CameraState()
    private var foreground = false
    private var device: AVCaptureDevice?
    private var probe: AVCaptureVideoDataOutput?
    private var movie: AVCaptureMovieFileOutput?
    private var currentURL: URL?
    private var captureReport = ""
    private var stopWhenStarted = false
    private var observers: [NSObjectProtocol] = []

    override init() {
        super.init()
        for name in [AVCaptureSession.runtimeErrorNotification, AVCaptureSession.wasInterruptedNotification,
                     AVCaptureSession.interruptionEndedNotification] {
            observers.append(NotificationCenter.default.addObserver(
                forName: name, object: session, queue: nil
            ) { [weak self] note in
                let error = (note.userInfo?[AVCaptureSessionErrorKey] as? NSError)?.localizedDescription
                self?.queue.async { [weak self] in self?.sessionEvent(name, error: error) }
            })
        }
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    private func publish() { onChange?(state) }

    func activate(camera: Bool, audio: Bool) {
        queue.async {
            self.foreground = true
            self.state.permissionBlocked = !camera
            guard camera else {
                self.unavailable("Camera access is denied or restricted. Check Settings.")
                return
            }
            if self.state.phase == .idle { self.configure(id: self.state.selectedID, audio: audio) }
        }
    }

    func deactivate() {
        queue.async {
            self.foreground = false
            self.state.ready = false
            self.state.message = "Camera paused"
            self.probe?.setSampleBufferDelegate(nil, queue: nil)
            self.probe = nil
            self.stopIfNecessary()
            if self.state.phase == .idle || self.state.phase == .inspecting {
                self.session.stopRunning()
            }
            self.publish()
        }
    }

    func select(_ id: String) {
        queue.async {
            guard self.foreground, self.state.ready, self.state.phase == .idle,
                  id != self.state.selectedID else { return }
            self.configure(id: id, audio: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized)
        }
    }

    func updateMeters() {
        queue.async {
            guard self.state.ready, let device = self.device else { return }
            self.state.telemetry = CameraCapabilities.telemetry(device)
            self.publish()
        }
    }

    private func sessionEvent(_ name: Notification.Name, error: String?) {
        guard foreground else { return }
        if name == AVCaptureSession.interruptionEndedNotification {
            if state.phase == .idle {
                configure(id: state.selectedID, audio: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized)
            }
        } else {
            stopIfNecessary()
            unavailable(error ?? "Camera interrupted. Retry when available.")
        }
    }

    private func stopIfNecessary() {
        if state.phase == .starting { stopWhenStarted = true }
        if state.phase.accept(.stop) { movie?.stopRecording() }
    }

    private func unavailable(_ reason: String) {
        state.ready = false
        state.message = reason
        probe?.setSampleBufferDelegate(nil, queue: nil)
        probe = nil
        if state.phase == .idle { session.stopRunning() }
        publish()
    }

    private func bestPreset() -> NativePreset? {
        NativePreset.preferred { session.canSetSessionPreset($0.value) }
    }

    private func configure(id: String?, audio: Bool) {
        state.ready = false
        state.message = "Measuring camera output…"
        state.probe = "Waiting for a live frame"
        state.configuration = ""
        state.capabilities = nil
        state.telemetry = ""
        state.microphone = false
        let devices = CameraDiscovery.devices()
        state.lenses = devices.map(CameraDiscovery.lens)
        guard let selected = devices.first(where: { $0.uniqueID == id }) ?? devices.first else {
            unavailable("No supported camera was discovered.")
            return
        }
        state.selectedID = selected.uniqueID
        publish()
        session.stopRunning()
        probe?.setSampleBufferDelegate(nil, queue: nil)
        probe = nil
        movie = nil
        device = selected
        do {
            let input = try AVCaptureDeviceInput(device: selected)
            let data = AVCaptureVideoDataOutput()
            data.alwaysDiscardsLateVideoFrames = true
            session.beginConfiguration()
            session.outputs.forEach { session.removeOutput($0) }
            session.inputs.forEach { session.removeInput($0) }
            if session.canSetSessionPreset(.high) { session.sessionPreset = .high }
            guard session.canAddInput(input) else {
                session.commitConfiguration()
                throw LabError("Cannot attach this camera.")
            }
            session.addInput(input)
            if audio, let mic = AVCaptureDevice.default(for: .audio),
               let audioInput = try? AVCaptureDeviceInput(device: mic), session.canAddInput(audioInput) {
                session.addInput(audioInput)
                state.microphone = true
            }
            if session.canAddOutput(data) {
                session.addOutput(data)
                if let preset = bestPreset() { session.sessionPreset = preset.value }
                probe = data
                data.setSampleBufferDelegate(self, queue: queue)
            }
            session.commitConfiguration()
            state.capabilities = CameraCapabilities(device: selected)
            guard probe != nil else {
                state.probe = "Data output unavailable for this session."
                prepareMovie()
                return
            }
            session.startRunning()
            let offered = data.availableVideoPixelFormatTypes.map(FormatReport.pixel)
            state.probe = """
            Device format during probe
            \(CameraCapabilities.describe(selected.activeFormat))
            Offered · \(offered.isEmpty ? "none reported" : offered.joined(separator: ", "))
            """
            queue.asyncAfter(deadline: .now() + 4) { [weak self, weak data] in
                guard let self, let data, self.probe === data else { return }
                self.state.probe += "\nDelivered · no frame within 4 s"
                self.prepareMovie()
            }
        } catch { unavailable(error.localizedDescription) }
    }

    // Detach the data output before negotiating a movie. The two paths may differ.
    private func prepareMovie() {
        guard foreground, let device else { return }
        probe?.setSampleBufferDelegate(nil, queue: nil)
        session.beginConfiguration()
        if let probe { session.removeOutput(probe) }
        probe = nil
        let output = AVCaptureMovieFileOutput()
        output.minFreeDiskSpaceLimit = 256 * 1024 * 1024
        if session.canSetSessionPreset(.high) { session.sessionPreset = .high }
        guard session.canAddOutput(output) else {
            session.commitConfiguration()
            unavailable("Movie output unavailable on this lens.")
            return
        }
        session.addOutput(output)
        guard let preset = bestPreset() else {
            session.commitConfiguration()
            unavailable("No supported movie preset.")
            return
        }
        session.sessionPreset = preset.value
        session.commitConfiguration()
        if !session.isRunning { session.startRunning() }
        guard session.isRunning, let connection = output.connection(with: .video), connection.isActive else {
            unavailable("No active movie connection.")
            return
        }
        if connection.isVideoOrientationSupported { connection.videoOrientation = .portrait }
        let codecs = output.availableVideoCodecTypes
        let preferred = [AVVideoCodecType.hevc, .h264].first { codecs.contains($0) }
        if let preferred {
            output.setOutputSettings([AVVideoCodecKey: preferred], for: connection)
        }
        movie = output
        state.microphone = output.connection(with: .audio)?.isActive == true
        state.configuration = """
        \(preset.rawValue) · requested codec \(preferred?.rawValue ?? "system default")
        \(CameraCapabilities.describe(device.activeFormat))
        Active · \(CameraCapabilities.color(device.activeColorSpace)) · HDR \(device.isVideoHDREnabled ? "on" : "off")
        Audio · \(state.microphone ? "connected" : "off — silent video")
        """
        state.telemetry = CameraCapabilities.telemetry(device)
        state.ready = true
        state.message = ""
        publish()
    }

    func toggleRecording() {
        queue.async {
            guard self.foreground, self.state.ready, let movie = self.movie else { return }
            if self.state.phase.accept(.stop) {
                movie.stopRecording()
            } else if self.state.phase.accept(.request) {
                let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                let url = folder.appendingPathComponent("CineLog-\(UUID().uuidString).mov")
                self.state.notice = nil
                self.stopWhenStarted = false
                self.currentURL = url
                self.captureReport = self.state.report
                movie.startRecording(to: url, recordingDelegate: self)
            }
            self.publish()
        }
    }

    // Only the capture queue may match an asynchronous inspection to the current take.
    private func deliverInspection(for url: URL, report: RecordingReport?, notice: String?) {
        queue.async {
            guard self.currentURL == url, self.state.phase == .inspecting else { return }
            self.complete(report, notice: notice)
        }
    }

    private func complete(_ report: RecordingReport?, notice: String?) {
        dispatchPrecondition(condition: .onQueue(queue))
        currentURL = nil
        state.startTime = nil
        state.notice = notice
        if let report { state.clip = report }
        _ = state.phase.accept(report == nil ? .failed : .finished)
        if !foreground { session.stopRunning() }
        publish()
        if foreground && !state.ready && !session.isInterrupted && !state.permissionBlocked {
            configure(id: state.selectedID, audio: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized)
        }
    }
}

extension CameraSession: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard output === probe, let image = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let pixel = FormatReport.pixel(CVPixelBufferGetPixelFormatType(image))
        state.probe += "\nDelivered · \(CVPixelBufferGetWidth(image)) × \(CVPixelBufferGetHeight(image)) · \(pixel)"
        // Leave the delegate before reconfiguring, without retaining the buffer.
        probe?.setSampleBufferDelegate(nil, queue: nil)
        queue.async { [weak self, weak output] in
            guard let self, let output, self.probe === output else { return }
            self.prepareMovie()
        }
    }
}

extension CameraSession: AVCaptureFileOutputRecordingDelegate {
    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL,
                    from connections: [AVCaptureConnection]) {
        queue.async {
            guard fileURL == self.currentURL, self.state.phase.accept(.began) else { return }
            self.state.startTime = Date()
            if self.stopWhenStarted { self.stopIfNecessary() }
            self.publish()
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo url: URL,
                    from connections: [AVCaptureConnection], error: Error?) {
        queue.async {
            guard url == self.currentURL, self.state.phase.accept(.closed) else { return }
            self.state.startTime = nil
            if !self.foreground { self.session.stopRunning() }
            if let error = error as NSError?,
               error.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool != true {
                self.complete(nil, notice: "Recording failed · \(error.localizedDescription)")
                return
            }
            let snapshot = self.captureReport
            self.publish()
            Task {
                do {
                    let report = try await RecordingReport.inspect(url)
                    let warning = error.map { "Recording stopped · \($0.localizedDescription)" }
                    let sidecar = url.deletingPathExtension().appendingPathExtension("txt")
                    let contents = [url.lastPathComponent, report.details, warning, snapshot]
                        .compactMap { $0 }.joined(separator: "\n\n")
                    let note: String?
                    do {
                        try contents.write(to: sidecar, atomically: true, encoding: .utf8)
                        note = warning
                    } catch {
                        note = "Movie saved. Could not save measurements · \(error.localizedDescription)"
                    }
                    self.deliverInspection(for: url, report: report, notice: note)
                } catch {
                    let message = "Could not verify \(url.lastPathComponent) · \(error.localizedDescription)"
                    self.deliverInspection(for: url, report: nil, notice: message)
                }
            }
        }
    }
}
