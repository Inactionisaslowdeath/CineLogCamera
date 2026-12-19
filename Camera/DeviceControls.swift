import AVFoundation

enum DeviceControls {
    static func read(_ d: AVCaptureDevice) -> ControlValues {
        let gains = d.deviceWhiteBalanceGains
        return ControlValues(iso: Double(d.iso), seconds: d.exposureDuration.seconds,
                             red: Double(gains.redGain), green: Double(gains.greenGain),
                             blue: Double(gains.blueGain), position: Double(d.lensPosition),
                             exposure: d.exposureMode == .custom, white: d.whiteBalanceMode == .locked,
                             focus: d.focusMode == .locked)
    }

    static func limits(_ d: AVCaptureDevice) -> ControlLimits? {
        let f = d.activeFormat
        return ControlLimits(lowISO: Double(f.minISO), highISO: Double(f.maxISO),
                             minimum: f.minExposureDuration.seconds, maximum: f.maxExposureDuration.seconds,
                             frame: d.activeVideoMinFrameDuration.seconds, maxGain: Double(d.maxWhiteBalanceGain),
                             exposure: d.isExposureModeSupported(.custom) && d.isExposureModeSupported(.continuousAutoExposure),
                             white: d.isLockingWhiteBalanceWithCustomDeviceGainsSupported &&
                                d.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance),
                             focus: d.isLockingFocusWithCustomLensPositionSupported &&
                                d.isFocusModeSupported(.continuousAutoFocus))
    }

    // Called on the session queue. Every setter is checked before the first mutation.
    static func apply(_ c: ControlValues, to d: AVCaptureDevice, group: DispatchGroup,
                      exposureOnly: Bool = false) throws {
        try d.lockForConfiguration()
        defer { d.unlockForConfiguration() }
        if c.manual && limits(d)?.accepts(c) != true { throw LabError("Controls outside current camera limits.") }
        if c.exposure {
            let f = d.activeFormat
            var duration = CMTime(seconds: c.seconds, preferredTimescale: 1_000_000_000)
            if CMTimeCompare(duration, f.minExposureDuration) < 0 { duration = f.minExposureDuration }
            if CMTimeCompare(duration, f.maxExposureDuration) > 0 { duration = f.maxExposureDuration }
            if CMTimeCompare(duration, d.activeVideoMinFrameDuration) > 0 { duration = d.activeVideoMinFrameDuration }
            group.enter()
            d.setExposureModeCustom(duration: duration, iso: Float(c.iso)) { _ in group.leave() }
        } else if d.isExposureModeSupported(.continuousAutoExposure) {
            d.exposureMode = .continuousAutoExposure
        }
        if exposureOnly { return }
        if c.white {
            let gains = AVCaptureDevice.WhiteBalanceGains(redGain: Float(c.red), greenGain: Float(c.green),
                                                         blueGain: Float(c.blue))
            group.enter()
            d.setWhiteBalanceModeLocked(with: gains) { _ in group.leave() }
        } else if d.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
            d.whiteBalanceMode = .continuousAutoWhiteBalance
        }
        if c.focus {
            group.enter()
            d.setFocusModeLocked(lensPosition: Float(c.position)) { _ in group.leave() }
        } else if d.isFocusModeSupported(.continuousAutoFocus) {
            d.focusMode = .continuousAutoFocus
        }
    }
}
