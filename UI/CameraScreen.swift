import AVFoundation
import SwiftUI

private final class Viewfinder: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let connection = preview.connection, connection.isVideoOrientationSupported {
            connection.videoOrientation = .portrait
        }
    }
}

private struct Preview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> Viewfinder {
        let view = Viewfinder()
        view.preview.videoGravity = .resizeAspect
        view.preview.session = session
        return view
    }

    func updateUIView(_ view: Viewfinder, context: Context) {
        if view.preview.connection?.videoOrientation != .portrait { view.setNeedsLayout() }
    }
}

struct CameraScreen: View {
    @StateObject private var manager = CameraManager()
    @Environment(\.scenePhase) private var scene
    @State private var confirmSweep = false
    @State private var showLab = false
    @State private var showControls = false
    @State private var review: RecordingReport?
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    private var state: CameraState { manager.state }

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text("CINELOG").tracking(2).bold()
                Text("LAB").foregroundStyle(.orange)
                Spacer()
                Label(manager.storage, systemImage: "internaldrive")
                Label(manager.battery, systemImage: "battery.100")
            }
            .font(.caption.monospacedDigit())
            .lineLimit(1).minimumScaleFactor(0.7)

            ZStack {
                Preview(session: manager.capture.session)
                if state.ready {
                    VStack {
                        HStack {
                            Text(state.lensName.uppercased())
                            Spacer()
                            status
                        }
                        Spacer()
                        HStack(alignment: .bottom) {
                            Text(state.telemetry)
                            Spacer()
                            Image(systemName: state.microphone ? "mic.fill" : "mic.slash.fill")
                                .foregroundStyle(state.microphone ? Color.white : .orange)
                                .accessibilityLabel(state.microphone ? "Microphone connected" : "Silent recording")
                        }
                    }
                    .padding(12)
                    .font(.caption.monospaced().weight(.medium))
                    .shadow(color: .black, radius: 2)
                    .background(LinearGradient(colors: [.black.opacity(0.65), .clear, .clear, .black.opacity(0.65)],
                                               startPoint: .top, endPoint: .bottom))
                } else {
                    VStack(spacing: 16) {
                        Text(state.message).multilineTextAlignment(.center)
                        if state.permissionBlocked {
                            Link("Open Settings", destination: URL(string: UIApplication.openSettingsURLString)!)
                        } else if state.message.hasSuffix("…") || state.message == "Preparing camera" {
                            ProgressView()
                        } else if state.phase == .idle {
                            Button("Retry camera") { manager.start(retry: true) }
                        }
                    }
                    .padding()
                    .background(.black.opacity(0.82), in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()

            if let notice = state.notice {
                Text(notice).font(.caption).foregroundStyle(.orange).lineLimit(3)
            }
            Picker("Capture mode", selection: Binding(get: { state.hlg }, set: { manager.capture.useHLG($0) })) {
                Text("Native").tag(false)
                Text(HLGExperiment.label).tag(true)
            }
            .pickerStyle(.segmented)
            .disabled(state.sweeping || state.applying || state.phase != .idle || state.permissionBlocked || (!state.ready && !state.hlg))
            if state.hlg && state.ready {
                Text("MAIN   ·   x420   ·   12/12 UHD buffers   ·   HEVC requested")
                    .font(.caption2.monospaced()).foregroundStyle(.orange)
                    .lineLimit(1).minimumScaleFactor(0.72)
            }
            Button { showControls = true } label: {
                HStack {
                    Label("Controls", systemImage: "slider.horizontal.3")
                    Spacer()
                    Text(state.applying ? "Applying…" : state.requested.summary)
                        .lineLimit(1).minimumScaleFactor(0.75)
                    Image(systemName: "chevron.right")
                }
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 12).frame(minHeight: 44)
                .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
            }
            .disabled(state.sweeping || !state.ready || state.applying || state.limits == nil || state.phase != .idle)
            if state.hlg {
                sweepControls
            } else {
                HStack(spacing: 4) {
                    ForEach(state.lenses) { lens in
                        Button { manager.capture.select(lens.id) } label: {
                            Text(lens.name)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1).minimumScaleFactor(0.7)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .foregroundStyle(state.selectedID == lens.id ? Color.black : .white)
                                .background(state.selectedID == lens.id ? Color.orange : .white.opacity(0.1), in: Capsule())
                        }
                    }
                }
                .disabled(state.hlg || state.applying || !state.ready || state.phase != .idle)
            }

            HStack {
                Button { review = state.clip } label: {
                    Label("Last clip", systemImage: "play.rectangle")
                }
                .disabled(state.sweeping || state.clip == nil || state.phase != .idle)
                .frame(maxWidth: .infinity)
                Button { manager.capture.toggleRecording() } label: {
                    ZStack {
                        Circle().stroke(.white, lineWidth: 3).frame(width: 76, height: 76)
                        if state.phase == .recording {
                            RoundedRectangle(cornerRadius: 6).fill(.red).frame(width: 32, height: 32)
                        } else if state.phase == .idle {
                            Circle().fill(.red).frame(width: 62, height: 62)
                        } else { ProgressView() }
                    }
                }
                .accessibilityLabel(state.phase == .recording ? "Stop recording" : "Start recording")
                .disabled(state.sweeping || !state.ready || state.applying || state.controlError != nil ||
                            (state.phase != .idle && state.phase != .recording))
                .opacity(state.ready ? 1 : 0.45)
                Button { showLab = true } label: {
                    Label("Camera Lab", systemImage: "list.bullet.rectangle")
                }
                .disabled(state.sweeping || state.capabilities == nil || state.phase != .idle)
                .frame(maxWidth: .infinity)
            }
            .font(.caption.weight(.medium))
            .padding(.bottom, 6)
        }
        .padding(.horizontal, 12)
        .background(Color(white: 0.045).ignoresSafeArea())
        .onAppear { if scene == .active { manager.start() } }
        .onChange(of: scene) { phase in
            if phase == .active { manager.start() }
            if phase == .background { manager.pause() }
        }
        .onChange(of: state.sweeping) { running in
            UIApplication.shared.isIdleTimerDisabled = running
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .onReceive(timer) { _ in manager.tick() }
        .sheet(isPresented: $showLab) { CameraLabScreen(state: state) }
        .sheet(isPresented: $showControls) {
            if let limits = state.limits { ControlsScreen(manager: manager, limits: limits) }
        }
        .sheet(item: $review) { ClipScreen(clip: $0) }
    }

    @ViewBuilder private var sweepControls: some View {
        if let run = state.sweep {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(run.label) · \(run.stage.rawValue)")
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                    ProgressView(value: Double(run.index), total: Double(ShutterSweep.rates.count))
                        .tint(.orange)
                }
                Button("Cancel sweep") { manager.capture.cancelSweep() }
                    .font(.subheadline.bold()).tint(.orange)
                    .frame(minHeight: 44)
            }
        } else {
            Button { confirmSweep = true } label: {
                HStack {
                    Label("Shutter sweep", systemImage: "timer")
                    Spacer()
                    Text("ISO 34 · 7 × 8 s").monospacedDigit()
                }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 12).frame(minHeight: 44)
                .background(.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
            }
            .tint(.orange)
            .disabled(!state.ready || state.applying || state.phase != .idle)
            .alert("Start shutter sweep?", isPresented: $confirmSweep) {
                Button("Start sweep") { manager.capture.startSweep() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Hold the phone steady. Current white balance and focus will lock at ISO 34. Seven clips take about 75 seconds.\n\n1/60 → 1/30 → 1/120 → 1/250 → 1/500 → 1/1000 → 1/60 s")
            }
        }
    }

    @ViewBuilder private var status: some View {
        switch state.phase {
        case .idle:
            Text(state.sweeping ? "SWEEP · ISO 34" : (state.clip == nil ? "STANDBY" : "LAST CLIP READY"))
        case .starting: Text("STARTING")
        case .recording:
            HStack {
                Circle().fill(.red).frame(width: 10, height: 10)
                Text("REC")
                if let start = state.startTime { Text(start, style: .timer).fixedSize() }
            }
        case .finishing: Text("SAVING")
        case .inspecting: Text("CHECKING FILE")
        }
    }
}
