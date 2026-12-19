import AVFoundation
import Foundation

struct RecordingReport: Identifiable {
    let url: URL
    let details: String
    let assessment: String?
    let matchesHLG: Bool
    let duration: Double
    var id: URL { url }

    static func inspect(_ url: URL, hlg: Bool) async throws -> Self {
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
        let atoms = CMFormatDescriptionGetExtension(description,
            extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? NSDictionary
        let depth = HLGExperiment.hevcDepth(atoms?["hvcC"] as? Data)
        let primaries = tag(kCMFormatDescriptionExtension_ColorPrimaries)
        let transfer = tag(kCMFormatDescriptionExtension_TransferFunction)
        let matrix = tag(kCMFormatDescriptionExtension_YCbCrMatrix)
        let colorMatches = primaries == (kCVImageBufferColorPrimaries_ITU_R_2020 as String)
            && transfer == (kCVImageBufferTransferFunction_ITU_R_2100_HLG as String)
            && matrix == (kCVImageBufferYCbCrMatrix_ITU_R_2020 as String)
        let matches = dimensions.width == 3840 && dimensions.height == 2160 && abs(fps - 30) < 0.5
            && ["hvc1", "hev1"].contains(codec) && depth == 10 && colorMatches
        let assessment = hlg ? (matches ? "File header matches 4K30 HEVC 10-bit HLG"
                                        : "File needs review · 4K30 HEVC 10-bit HLG unconfirmed") : nil
        let details = """
        \(dimensions.width) × \(dimensions.height) encoded · \(codec)
        \(String(format: "%.3f", fps)) nominal fps · \(String(format: "%.2f", duration)) s
        \(String(format: "%.2f", rate / 1_000_000)) Mb/s estimated · \(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
        Audio tracks · \(audio.count)
        Primaries · \(primaries)
        Transfer · \(transfer)
        Matrix · \(matrix)
        Encoded bit depth · \(depth.map { "\($0)-bit (hvcC)" } ?? "unverified")
        """
        return Self(url: url, details: details, assessment: assessment, matchesHLG: matches, duration: duration)
    }
}

struct LabError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
