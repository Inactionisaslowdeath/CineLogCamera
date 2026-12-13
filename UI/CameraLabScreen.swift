import AVKit
import SwiftUI

struct CameraLabScreen: View {
    let state: CameraState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let camera = state.capabilities {
                    Section(state.lensName) {
                        Text(camera.name).bold()
                        Text(camera.controls)
                    }
                    Section("Data output · separate live probe") {
                        Text(state.probe)
                        if state.hlg {
                            Text("This checks 12 buffers before recording. See Last clip for the separate movie header check.")
                                .foregroundStyle(.secondary)
                        }
                    }
                    Section("Native movie configuration") {
                        Text(state.configuration)
                        Text("Depth describes a pixel surface. The saved file is measured separately.")
                            .foregroundStyle(.secondary)
                    }
                    Section("Device formats · \(camera.formats.count)") {
                        ForEach(camera.formats.indices, id: \.self) { index in
                            VStack(alignment: .leading, spacing: 4) {
                                Text("FORMAT \(index + 1)").foregroundStyle(.orange)
                                Text(camera.formats[index])
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .font(.footnote.monospacedDigit())
            .textSelection(.enabled)
            .navigationTitle("Camera Lab")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    ShareLink(item: state.report) { Label("Share report", systemImage: "square.and.arrow.up") }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

struct ClipScreen: View {
    let clip: RecordingReport
    @State private var player: AVPlayer?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VideoPlayer(player: player).frame(height: 320)
                    if let assessment = clip.assessment {
                        Text(assessment).font(.headline).foregroundStyle(.orange)
                    }
                    Text(clip.url.lastPathComponent).font(.caption).foregroundStyle(.secondary)
                    Text(clip.details).font(.callout.monospacedDigit()).textSelection(.enabled)
                    ShareLink(item: clip.url) { Label("Share movie", systemImage: "film") }
                    ShareLink(item: clip.url.lastPathComponent + "\n" + clip.details) {
                        Label("Share measurements", systemImage: "doc.text")
                    }
                }
                .padding()
            }
            .navigationTitle("Last clip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .onAppear { player = AVPlayer(url: clip.url) }
            .onDisappear { player?.pause() }
        }
    }
}
