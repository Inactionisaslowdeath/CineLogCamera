import AVFoundation
import Foundation

struct Lens: Identifiable {
    let id: String
    let name: String
}

enum CameraDiscovery {
    static func devices() -> [AVCaptureDevice] {
        let types: [AVCaptureDevice.DeviceType] = [
            .builtInWideAngleCamera, .builtInUltraWideCamera, .builtInTelephotoCamera
        ]
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: types, mediaType: .video, position: .unspecified
        )
        return discovery.devices.sorted { rank($0) < rank($1) }
    }

    private static func rank(_ device: AVCaptureDevice) -> Int {
        if device.position == .front { return 3 }
        if device.deviceType == .builtInWideAngleCamera { return 0 }
        return device.deviceType == .builtInUltraWideCamera ? 1 : 2
    }

    static func lens(_ device: AVCaptureDevice) -> Lens {
        let name: String
        switch rank(device) {
        case 0: name = "Main"
        case 1: name = "Ultra wide"
        case 2: name = "Telephoto"
        default: name = "Front"
        }
        return Lens(id: device.uniqueID, name: name)
    }
}

struct CameraCapabilities {
    let name: String
    let controls: String
    let formats: [String]

    init(device: AVCaptureDevice) {
        name = device.localizedName
        var focus = [String]()
        if device.isFocusModeSupported(.autoFocus) { focus.append("auto") }
        if device.isFocusModeSupported(.continuousAutoFocus) { focus.append("continuous") }
        if device.isFocusModeSupported(.locked) { focus.append("lock") }
        if device.isLockingFocusWithCustomLensPositionSupported { focus.append("custom position") }
        if device.isFocusPointOfInterestSupported { focus.append("point") }
        var wb = [String]()
        if device.isWhiteBalanceModeSupported(.autoWhiteBalance) { wb.append("auto") }
        if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { wb.append("continuous") }
        if device.isWhiteBalanceModeSupported(.locked) { wb.append("lock") }
        if device.isLockingWhiteBalanceWithCustomDeviceGainsSupported { wb.append("custom gains") }
        controls = """
        Focus · \(focus.isEmpty ? "none reported" : focus.joined(separator: ", "))
        White balance · \(wb.isEmpty ? "none reported" : wb.joined(separator: ", "))
        Custom exposure · \(device.isExposureModeSupported(.custom) ? "yes" : "no")
        """
        formats = device.formats.map(Self.describe)
    }

    static func color(_ space: AVCaptureColorSpace) -> String {
        switch space {
        case .sRGB: return "sRGB"
        case .P3_D65: return "P3 D65"
        case .HLG_BT2020: return "HLG BT.2020"
        default:
            if #available(iOS 17.0, *), space == .appleLog { return "Apple Log" }
            return "unknown (\(space.rawValue))"
        }
    }

    static func describe(_ format: AVCaptureDevice.Format) -> String {
        let description = format.formatDescription
        let size = CMVideoFormatDescriptionGetDimensions(description)
        let pixel = FormatReport.pixel(CMFormatDescriptionGetMediaSubType(description))
        let rates = format.videoSupportedFrameRateRanges.map {
            String(format: "%.4g–%.5g", $0.minFrameRate, $0.maxFrameRate)
        }
        let spaces = format.supportedColorSpaces.map(color)
        let iso = String(format: "%.1f–%.1f", format.minISO, format.maxISO)
        let min = FormatReport.seconds(format.minExposureDuration.seconds)
        let max = FormatReport.seconds(format.maxExposureDuration.seconds)
        return """
        \(size.width) × \(size.height)  ·  \(pixel)
        \(rates.isEmpty ? "unknown" : rates.joined(separator: ", ")) fps  ·  HDR \(format.isVideoHDRSupported ? "supported" : "unsupported")
        \(spaces.isEmpty ? "Color spaces unknown" : spaces.joined(separator: ", "))
        ISO \(iso)  ·  \(min)–\(max)
        """
    }

    static func telemetry(_ device: AVCaptureDevice) -> String {
        let size = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        let frame = device.activeVideoMinFrameDuration.seconds
        let fps = frame > 0 && frame.isFinite ? String(format: "%.2f", 1 / frame) : "—"
        let temp = device.temperatureAndTintValues(for: device.deviceWhiteBalanceGains).temperature
        return """
        \(size.width) × \(size.height)  ·  \(fps) fps max
        ISO \(String(format: "%.0f", device.iso))  ·  \(FormatReport.seconds(device.exposureDuration.seconds))  ·  \(String(format: "%.0f K", temp))
        """
    }
}
