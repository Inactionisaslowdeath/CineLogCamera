import AVFoundation
import Foundation

struct RecordingReport: Identifiable {
    let url: URL
    let details: String
    var id: URL { url }

    static func inspect(_ url: URL) async throws -> Self {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0,
              let video = try await asset.loadTracks(withMediaType: .video).first,
              let description = try await video.load(.formatDescriptions).first else {
            throw LabError("The file has no readable video track or positive duration.")
        }
        let dimensions = CMVideoFormatDescriptionGetDimensions(description)
        let codec = FormatReport.fourCC(CMFormatDescriptionGetMediaSubType(description))
        let fps = try await video.load(.nominalFrameRate)
        let rate = try await video.load(.estimatedDataRate)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        let bytes = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard bytes > 0, dimensions.width > 0, dimensions.height > 0 else {
            throw LabError("Empty file or invalid video dimensions.")
        }
        func tag(_ key: CFString) -> String {
            guard let value = CMFormatDescriptionGetExtension(description, extensionKey: key) else {
                return "unknown"
            }
            return String(describing: value)
        }
        let details = """
        \(dimensions.width) × \(dimensions.height) encoded · \(codec)
        \(String(format: "%.3f", fps)) nominal fps · \(String(format: "%.2f", duration)) s
        \(String(format: "%.2f", rate / 1_000_000)) Mb/s estimated · \(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
        Audio tracks · \(audio.count)
        Primaries · \(tag(kCMFormatDescriptionExtension_ColorPrimaries))
        Transfer · \(tag(kCMFormatDescriptionExtension_TransferFunction))
        Matrix · \(tag(kCMFormatDescriptionExtension_YCbCrMatrix))
        Encoded bit depth · unverified
        """
        return Self(url: url, details: details)
    }
}

struct LabError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
