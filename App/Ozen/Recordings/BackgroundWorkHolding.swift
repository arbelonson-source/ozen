import UIKit

@MainActor
protocol BackgroundWorkHolding: AnyObject {
    func begin(onExpire: @escaping @MainActor () -> Void)
    func end()
}

@MainActor
final class DeviceBackgroundWork: BackgroundWorkHolding {
    private var task = UIBackgroundTaskIdentifier.invalid

    func begin(onExpire: @escaping @MainActor () -> Void) {
        guard task == .invalid else { return }
        task = UIApplication.shared.beginBackgroundTask(withName: "Ozen recording transcription") {
            MainActor.assumeIsolated { onExpire() }
        }
    }

    func end() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
}
