// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import AVFoundation
import CoreMotion
import ScanToPrintCore

/// Where the phone stands around the object, from the way it looks (see
/// CircleProgress). Needs no permission and stores nothing.
final class LookDirection {
    private let manager = CMMotionManager()

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 20
        manager.startDeviceMotionUpdates(using: .xArbitraryCorrectedZVertical)
    }

    func stop() { manager.stopDeviceMotionUpdates() }

    /// The back camera looks along the phone's -Z axis. Core Motion's matrix
    /// turns world into phone, so its third row is the phone's +Z axis in
    /// the world: exactly the direction from the object back to the phone.
    var now: (azimuthDeg: Double, elevationDeg: Double)? {
        guard let motion = manager.deviceMotion else { return nil }
        let m = motion.attitude.rotationMatrix
        let azimuth = atan2(m.m32, m.m31) * 180 / .pi
        let elevation = asin(max(-1, min(1, -motion.gravity.z))) * 180 / .pi
        return (azimuth < 0 ? azimuth + 360 : azimuth, elevation)
    }
}

/// The phone's light. The scan session owns the camera, so iOS may refuse;
/// then the answer is false and the screen says so.
enum Torch {
    private static var device: AVCaptureDevice? { AVCaptureDevice.default(for: .video) }
    static var exists: Bool { device?.hasTorch ?? false }
    static var isOn: Bool { device?.torchMode == .on }

    static func set(_ on: Bool) -> Bool {
        guard let device, device.hasTorch, !on || device.isTorchAvailable else { return false }
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            // Half power: less shine on the object and less heat.
            if on { try device.setTorchModeOn(level: 0.5) } else { device.torchMode = .off }
            return true
        } catch { return false }
    }
}
