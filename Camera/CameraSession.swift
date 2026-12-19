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
    private var experiment = HLGExperiment()
    private var probeFinished = false
    private var movie: AVCaptureMovieFileOutput?
    private var currentURL: URL?
    private var captureReport = ""
    private var controlID = UUID()
    private var trace: ExposureTrace?
    private var logTimer: DispatchSourceTimer?
    private var retained: ControlValues?
    private var sweepStopReason: String?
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
            if self.state.phase == .idle && !self.state.sweeping { self.configure(id: self.state.selectedID, audio: audio) }
        }
    }

    func deactivate() {
        queue.async {
            self.foreground = false
            self.endSweep("Camera paused")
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
            guard self.foreground, self.state.ready, !self.state.hlg, self.state.phase == .idle,
                  !self.state.applying, id != self.state.selectedID else { return }
            self.configure(id: id, audio: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized)
        }
    }

    func useHLG(_ enabled: Bool) {
        queue.async {
            guard self.foreground, self.state.phase == .idle, !self.state.permissionBlocked,
                  !self.state.sweeping, !self.state.applying, enabled != self.state.hlg else { return }
            self.state.hlg = enabled
            self.configure(id: self.state.selectedID, audio: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized)
        }
    }

    func updateMeters() {
        queue.async {
            guard self.state.ready, let device = self.device else { return }
            self.state.telemetry = CameraCapabilities.telemetry(device)
            self.state.actual = DeviceControls.read(device)
            self.publish()
        }
    }

    func applyControls(_ draft: ControlValues, for id: String?) {
        queue.async {
            guard self.foreground, self.state.ready, self.state.phase == .idle, !self.state.applying,
                  !self.state.sweeping, id == self.state.selectedID, let d = self.device else { return }
            self.setControls(draft.normalized, device: d)
        }
    }

    private func setControls(_ target: ControlValues, device d: AVCaptureDevice) {
        let step = state.sweep?.stepID
        let group = DispatchGroup()
        let token = UUID()
        do {
            guard !target.manual || DeviceControls.limits(d)?.accepts(target) == true else {
                throw LabError("Camera limits changed. Reopen Controls.")
            }
            try DeviceControls.apply(target, to: d, group: group, exposureOnly: (state.sweep?.index ?? 0) > 0)
        } catch {
            self.state.notice = error.localizedDescription
            self.endSweep(error.localizedDescription)
            self.publish()
            return
        }
        self.controlID = token
        self.state.applying = true
        self.state.requested = target
        self.state.notice = nil
        self.state.controlError = nil
        self.retained = nil
        self.publish()
        group.notify(queue: self.queue) { [weak self] in
            guard let self, self.controlID == token, self.state.applying else { return }
            self.state.applying = false
            guard self.foreground, self.state.ready else { return }
            let actual = DeviceControls.read(d)
            self.state.actual = actual
            self.state.telemetry = CameraCapabilities.telemetry(d)
            self.state.limits = DeviceControls.limits(d)
            if self.state.hlg && !self.stillHLG(d) {
                self.unavailable("Frame timing changed. Retry before recording.")
                return
            }
            let wrongMode = (target.exposure != actual.exposure) ||
                (self.state.limits?.white == true && target.white != actual.white) ||
                (self.state.limits?.focus == true && target.focus != actual.focus)
            if wrongMode {
                self.state.controlError = "Lock state changed. Reapply controls or reset to Auto."
            } else {
                var baseline = actual
                baseline.exposure = target.exposure
                baseline.white = target.white
                baseline.focus = target.focus
                self.retained = baseline
            }
            let differences = actual.issues(comparedTo: target)
            self.state.lockNote = differences.isEmpty ? "Applied" :
                "Readback differs from request · " + differences.joined(separator: ", ")
            self.state.notice = self.state.controlError ?? (differences.isEmpty ? nil : self.state.lockNote)
            if let step {
                if self.state.sweep?.applied(step: step) == true {
                    if let failure = self.state.controlError {
                        self.endSweep(failure)
                    } else {
                        self.state.notice = nil
                        self.queue.asyncAfter(deadline: .now() + .seconds(ShutterSweep.settleSeconds)) { [weak self] in
                            self?.recordSweepStep(step)
                        }
                    }
                } else if let reason = self.sweepStopReason {
                    self.state.notice = reason
                }
            }
            self.publish()
        }
        self.queue.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.controlID == token, self.state.applying else { return }
            self.state.applying = false
            self.state.controlError = "Settings timed out. Reapply controls or reset to Auto."
            self.state.notice = self.state.controlError
            self.endSweep("Settings timed out")
            self.publish()
        }
    }

    private func logSample(_ event: String) {
        guard trace != nil, let d = device, let output = movie else { return }
        let values = DeviceControls.read(d)
        state.actual = values
        let mode = output.connection(with: .video)?.activeVideoStabilizationMode.rawValue ?? -99
        trace?.append(event: event, host: CMClockGetTime(CMClockGetHostTimeClock()).seconds,
                      date: Date(), movie: output.recordedDuration.seconds, actual: values,
                      minFrame: d.activeVideoMinFrameDuration.seconds, maxFrame: d.activeVideoMaxFrameDuration.seconds,
                      stabilization: mode, thermal: ProcessInfo.processInfo.thermalState.rawValue,
                      formatOK: !state.hlg || stillHLG(d))
        if let run = state.sweep {
            let issues = Set(run.issues(values)).union(trace?.warnings ?? [])
            if !issues.isEmpty || mode != 0 {
                endSweep(mode != 0 ? "Stabilization changed" : issues.sorted().joined(separator: ", "))
                publish()
            }
        }
    }

    private func startLogging(_ url: URL) {
        logSample("start")
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .milliseconds(500), repeating: .milliseconds(500))
        timer.setEventHandler { [weak self] in
            guard let self, self.currentURL == url, self.state.phase == .recording else { return }
            self.logSample("sample")
        }
        logTimer = timer
        timer.resume()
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
        endSweep(reason)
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

    // The older video HDR toggle is not an HLG selector. Choose the actual 10-bit format.
    private func setHLG(_ camera: AVCaptureDevice) throws {
        let candidates = camera.formats.filter { format in
            let desc = format.formatDescription
            let size = CMVideoFormatDescriptionGetDimensions(desc)
            return HLGExperiment.matches(width: Int(size.width), height: Int(size.height),
                                         pixel: CMFormatDescriptionGetMediaSubType(desc))
                && format.supportedColorSpaces.contains(.HLG_BT2020)
                && format.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= 30 && $0.maxFrameRate >= 30 }
        }
        func maximum(_ f: AVCaptureDevice.Format) -> Double {
            f.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? .infinity
        }
        guard let format = candidates.min(by: { maximum($0) < maximum($1) }) else {
            throw LabError("Main camera does not offer 4K30 x420 with HLG BT.2020.")
        }
        try camera.lockForConfiguration()
        defer { camera.unlockForConfiguration() }
        camera.activeFormat = format
        if camera.activeColorSpace != .HLG_BT2020 { camera.activeColorSpace = .HLG_BT2020 }
        let duration = CMTime(value: 1, timescale: 30)
        camera.activeVideoMinFrameDuration = duration
        camera.activeVideoMaxFrameDuration = duration
    }

    private func stillHLG(_ camera: AVCaptureDevice) -> Bool {
        let desc = camera.activeFormat.formatDescription
        let size = CMVideoFormatDescriptionGetDimensions(desc)
        let duration = CMTime(value: 1, timescale: 30)
        return HLGExperiment.matches(width: Int(size.width), height: Int(size.height),
                                     pixel: CMFormatDescriptionGetMediaSubType(desc))
            && camera.activeColorSpace == .HLG_BT2020
            && CMTimeCompare(camera.activeVideoMinFrameDuration, duration) == 0
            && CMTimeCompare(camera.activeVideoMaxFrameDuration, duration) == 0
    }

    private func configure(id: String?, audio: Bool) {
        endSweep("Camera configuration changed")
        controlID = UUID()
        retained = nil
        state.limits = nil
        state.requested = ControlValues()
        state.controlError = nil
        state.lockNote = ""
        state.applying = false
        state.ready = false
        state.message = state.hlg ? "Checking 4K30 HLG buffers…" : "Measuring camera output…"
        state.notice = nil
        experiment = HLGExperiment()
        probeFinished = false
        state.probe = "Waiting for a live frame"
        state.configuration = ""
        state.capabilities = nil
        state.telemetry = ""
        state.microphone = false
        let devices = CameraDiscovery.devices()
        state.lenses = devices.map(CameraDiscovery.lens)
        let main = devices.first { $0.position == .back && $0.deviceType == .builtInWideAngleCamera }
        let requested = devices.first { $0.uniqueID == id } ?? devices.first
        guard let selected = state.hlg ? main : requested else {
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
            session.automaticallyConfiguresCaptureDeviceForWideColor = !state.hlg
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
                if state.hlg {
                    do { try setHLG(selected) }
                    catch {
                        session.commitConfiguration()
                        throw error
                    }
                } else if let preset = bestPreset() { session.sessionPreset = preset.value }
                probe = data
                data.setSampleBufferDelegate(self, queue: queue)
            }
            session.commitConfiguration()
            state.capabilities = CameraCapabilities(device: selected)
            guard probe != nil else {
                state.probe = "Data output unavailable for this session."
                if state.hlg { throw LabError(state.probe) }
                prepareMovie()
                return
            }
            if state.hlg {
                guard data.availableVideoPixelFormatTypes.contains(HLGExperiment.pixel) else {
                    state.probe = "Offered · " + data.availableVideoPixelFormatTypes.map(FormatReport.pixel).joined(separator: ", ")
                    throw LabError("The data output did not offer x420. See Camera Lab.")
                }
                data.automaticallyConfiguresOutputBufferDimensions = false
                data.deliversPreviewSizedOutputBuffers = false
                data.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: HLGExperiment.pixel]
            }
            session.startRunning()
            if state.hlg && !stillHLG(selected) {
                throw LabError("4K30 HLG was not retained at probe startup.")
            }
            let offered = data.availableVideoPixelFormatTypes.map(FormatReport.pixel)
            state.probe = """
            Device format during probe
            \(CameraCapabilities.describe(selected.activeFormat))
            Offered · \(offered.isEmpty ? "none reported" : offered.joined(separator: ", "))
            """
            queue.asyncAfter(deadline: .now() + 4) { [weak self, weak data] in
                guard let self, let data, self.probe === data, !self.probeFinished else { return }
                if self.state.hlg {
                    self.state.probe += "\n" + self.experiment.summary
                    self.unavailable("HLG probe timed out after \(self.experiment.count) frames. Retry or choose Native.")
                    return
                }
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
        if !state.hlg && session.canSetSessionPreset(.high) { session.sessionPreset = .high }
        guard session.canAddOutput(output) else {
            session.commitConfiguration()
            unavailable("Movie output unavailable on this lens.")
            return
        }
        session.addOutput(output)
        let presetName: String
        if state.hlg {
            do { try setHLG(device) }
            catch {
                session.commitConfiguration()
                unavailable(error.localizedDescription)
                return
            }
            presetName = HLGExperiment.label
        } else if let preset = bestPreset() {
            session.sessionPreset = preset.value
            presetName = preset.rawValue
        } else {
            session.commitConfiguration()
            unavailable("No supported movie preset.")
            return
        }
        session.commitConfiguration()
        if !session.isRunning { session.startRunning() }
        guard session.isRunning, let connection = output.connection(with: .video), connection.isActive else {
            unavailable("No active movie connection.")
            return
        }
        if connection.isVideoOrientationSupported { connection.videoOrientation = .portrait }
        if connection.isVideoStabilizationSupported { connection.preferredVideoStabilizationMode = .off }
        do { try DeviceControls.apply(ControlValues(), to: device, group: DispatchGroup()) }
        catch { unavailable(error.localizedDescription); return }
        let codecs = output.availableVideoCodecTypes
        if state.hlg && (!codecs.contains(.hevc) || !stillHLG(device) || !experiment.passed) {
            unavailable("The movie output could not retain 4K30 HLG with HEVC.")
            return
        }
        let preferred = [AVVideoCodecType.hevc, .h264].first { codecs.contains($0) }
        if let preferred {
            output.setOutputSettings([AVVideoCodecKey: preferred], for: connection)
        }
        movie = output
        state.limits = DeviceControls.limits(device)
        state.actual = DeviceControls.read(device)
        state.microphone = output.connection(with: .audio)?.isActive == true
        state.configuration = """
        \(presetName) · requested codec \(preferred?.rawValue ?? "system default")
        \(CameraCapabilities.describe(device.activeFormat))
        Active · \(CameraCapabilities.color(device.activeColorSpace)) · camera HDR flag \(device.isVideoHDREnabled ? "on" : "off")
        Audio · \(state.microphone ? "connected" : "off — silent video")
        Stabilization · \(connection.activeVideoStabilizationMode.rawValue) (0 is off)
        """
        state.telemetry = CameraCapabilities.telemetry(device)
        state.ready = true
        state.message = ""
        publish()
    }

    func startSweep() {
        queue.async {
            guard self.foreground, self.state.ready, self.state.hlg, self.state.phase == .idle,
                  !self.state.sweeping, !self.state.applying, let d = self.device else { return }
            guard let limits = DeviceControls.limits(d),
                  let run = ShutterSweep(sample: DeviceControls.read(d), limits: limits) else {
                self.state.notice = "Cannot lock ISO 34, current WB and focus across all shutter speeds."
                self.publish()
                return
            }
            self.sweepStopReason = nil
            self.state.sweep = run
            self.applySweepStep()
        }
    }

    func cancelSweep() {
        queue.async {
            self.endSweep("Cancelled")
            self.publish()
        }
    }

    private func endSweep(_ reason: String) {
        guard let run = state.sweep else { return }
        state.sweep = nil
        sweepStopReason = "Sweep stopped at \(run.label) · \(reason)"
        state.notice = sweepStopReason
        stopIfNecessary()
    }

    private func applySweepStep() {
        guard let run = state.sweep, run.stage == .applying else { return }
        guard foreground, state.ready, state.hlg, stillRunning, state.phase == .idle,
              let d = device, stillHLG(d), movie?.connection(with: .video)?.isActive == true else {
            endSweep("4K30 HLG unavailable")
            publish()
            return
        }
        if ProcessInfo.processInfo.thermalState.rawValue >= 2 {
            endSweep("Let the phone cool down")
            publish()
            return
        }
        setControls(run.target, device: d)
    }

    private var stillRunning: Bool { session.isRunning && !session.isInterrupted }

    private func recordSweepStep(_ step: UUID) {
        guard var run = state.sweep, run.stepID == step, run.stage == .settling else { return }
        guard foreground, state.ready, stillRunning, state.phase == .idle, let d = device,
              let output = movie, stillHLG(d), output.connection(with: .video)?.isActive == true else {
            endSweep("Camera unavailable")
            publish()
            return
        }
        let actual = DeviceControls.read(d)
        guard run.begin(step: step, actual: actual) else {
            endSweep("Check " + run.issues(actual).joined(separator: ", "))
            publish()
            return
        }
        retained = actual
        state.sweep = run
        beginMovie(output, device: d)
        queue.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.state.sweep?.stepID == step, self.state.phase == .starting else { return }
            self.endSweep("Recording did not start in time")
            self.publish()
        }
        publish()
    }

    func toggleRecording() {
        queue.async {
            guard self.foreground, self.state.ready, !self.state.sweeping,
                  let movie = self.movie, let device = self.device,
                  !self.state.applying, self.state.controlError == nil else { return }
            if self.state.phase == .idle, let retained = self.retained,
               !DeviceControls.read(device).issues(comparedTo: retained).isEmpty {
                self.state.controlError = "Readback drifted. Reapply controls before recording."
                self.state.notice = self.state.controlError
                self.publish()
                return
            }
            if self.state.phase == .idle && self.state.hlg && !self.stillHLG(device) {
                self.unavailable("4K30 HLG configuration changed. Retry before recording.")
                return
            }
            if self.state.phase.accept(.stop) {
                movie.stopRecording()
            } else {
                self.sweepStopReason = nil
                self.beginMovie(movie, device: device)
            }
            self.publish()
        }
    }

    private func beginMovie(_ movie: AVCaptureMovieFileOutput, device: AVCaptureDevice) {
        guard state.phase.accept(.request) else { return }
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = folder.appendingPathComponent("CineLog-\(UUID().uuidString).mov")
        state.notice = nil
        stopWhenStarted = false
        currentURL = url
        state.actual = DeviceControls.read(device)
        state.telemetry = CameraCapabilities.telemetry(device)
        trace = ExposureTrace(requested: state.requested)
        captureReport = [state.sweep?.tag, state.report].compactMap { $0 }.joined(separator: "\n")
        movie.startRecording(to: url, recordingDelegate: self)
    }

    // Only the capture queue may match an asynchronous inspection to the current take.
    private func deliverInspection(for url: URL, report: RecordingReport?, notice: String?, written: Bool = false) {
        queue.async {
            guard self.currentURL == url, self.state.phase == .inspecting else { return }
            self.complete(report, notice: notice, written: written)
        }
    }

    private func complete(_ report: RecordingReport?, notice: String?, written: Bool = false) {
        dispatchPrecondition(condition: .onQueue(queue))
        currentURL = nil
        state.startTime = nil
        state.notice = notice
        if let report { state.clip = report }
        _ = state.phase.accept(report == nil ? .failed : .finished)
        if var run = state.sweep {
            let step = run.stepID
            if let report, run.advance(step: step, duration: report.duration, verified: written && report.matchesHLG) {
                if run.stage == .done {
                    state.sweep = nil
                    state.notice = "Sweep complete · 7 clips saved · ISO 34 · 1/60 s"
                } else {
                    state.sweep = run
                    applySweepStep()
                    return
                }
            } else {
                endSweep(written ? "Unexpected file format or duration" : notice ?? "File check failed")
            }
        } else if let reason = sweepStopReason {
            state.notice = reason
        }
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
        guard output === probe, !probeFinished, let image = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let code = CVPixelBufferGetPixelFormatType(image)
        let width = CVPixelBufferGetWidth(image), height = CVPixelBufferGetHeight(image)
        if experiment.count == 0 {
            state.probe += "\nDelivered · \(width) × \(height) · \(FormatReport.pixel(code))"
        }
        if state.hlg {
            func tag(_ key: CFString) -> String {
                guard let value = CVBufferCopyAttachment(image, key, nil) else { return "unknown" }
                return String(describing: value)
            }
            let p = tag(kCVImageBufferColorPrimariesKey)
            let t = tag(kCVImageBufferTransferFunctionKey)
            let m = tag(kCVImageBufferYCbCrMatrixKey)
            if experiment.count == 0 { state.probe += "\nFirst frame · \(p) · \(t) · \(m)" }
            experiment.accept(width: width, height: height, pixel: code,
                              time: CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds,
                              hlgTags: p == kCVImageBufferColorPrimaries_ITU_R_2020 as String
                                && t == kCVImageBufferTransferFunction_ITU_R_2100_HLG as String
                                && m == kCVImageBufferYCbCrMatrix_ITU_R_2020 as String)
            if let failure = experiment.failure {
                state.probe += "\n" + failure
                unavailable(failure)
                return
            }
            guard experiment.passed else { return }
            state.probe += "\n" + experiment.summary
        }
        probeFinished = true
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
            self.startLogging(fileURL)
            if self.stopWhenStarted { self.stopIfNecessary() }
            if let step = self.state.sweep?.stepID {
                self.queue.asyncAfter(deadline: .now() + .seconds(ShutterSweep.clipSeconds)) { [weak self] in
                    guard let self, self.currentURL == fileURL, self.state.phase == .recording,
                          self.state.sweep?.stop(step: step) == true else { return }
                    self.stopIfNecessary()
                    self.publish()
                }
            }
            self.publish()
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo url: URL,
                    from connections: [AVCaptureConnection], error: Error?) {
        queue.async {
            guard url == self.currentURL, self.state.phase.accept(.closed) else { return }
            self.logTimer?.cancel()
            self.logTimer = nil
            self.logSample("end")
            let measurements = self.trace
            self.trace = nil
            self.state.startTime = nil
            if !self.foreground { self.session.stopRunning() }
            if let error = error as NSError?,
               error.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool != true {
                self.complete(nil, notice: "Recording failed · \(error.localizedDescription)")
                return
            }
            let snapshot = self.captureReport
            let hlg = self.state.hlg
            self.publish()
            Task {
                var logNote = "Exposure log unavailable"
                var logFailed = true
                if let measurements {
                    do {
                        let csv = url.deletingPathExtension().appendingPathExtension("csv")
                        try measurements.csv.write(to: csv, atomically: true, encoding: .utf8)
                        logNote = "Exposure CSV · " + measurements.summary
                        logFailed = false
                    } catch { logNote = "Exposure CSV failed · \(error.localizedDescription)" }
                }
                do {
                    let report = try await RecordingReport.inspect(url, hlg: hlg)
                    let warning = error.map { "Recording stopped · \($0.localizedDescription)" }
                    let sidecar = url.deletingPathExtension().appendingPathExtension("txt")
                    let contents = [url.lastPathComponent, report.details, report.assessment, warning, logNote, snapshot]
                        .compactMap { $0 }.joined(separator: "\n\n")
                    let note: String?
                    var written = false
                    do {
                        try contents.write(to: sidecar, atomically: true, encoding: .utf8)
                        written = !logFailed && warning == nil && (measurements?.rows.count ?? 0) >= 3
                        note = [warning, logFailed ? nil : report.assessment, logNote].compactMap { $0 }.joined(separator: "\n")
                    } catch {
                        note = "Movie saved. Could not save measurements · \(error.localizedDescription)"
                    }
                    self.deliverInspection(for: url, report: report, notice: note, written: written)
                } catch {
                    let message = "Could not verify \(url.lastPathComponent) · \(error.localizedDescription)"
                    self.deliverInspection(for: url, report: nil, notice: message)
                }
            }
        }
    }
}
