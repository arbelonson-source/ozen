import AVFoundation
import Foundation
import OzenKit

@MainActor
final class CameraTorch: TorchLight {
    static let shared = CameraTorch()

    private var weLit = false

    static var exists: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-uiTestCameraLight") { return true }
        #endif
        return AVCaptureDevice.default(for: .video)?.hasTorch == true
    }

    func set(_ on: Bool) -> Bool {
        if !on && !weLit { return true }
        guard let device = AVCaptureDevice.default(for: .video), device.hasTorch else { return false }
        if on && (!device.isTorchAvailable || (device.torchMode == .on && !weLit)) { return false }
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            device.torchMode = on ? .on : .off
            weLit = on
            return true
        } catch {
            return false
        }
    }
}
