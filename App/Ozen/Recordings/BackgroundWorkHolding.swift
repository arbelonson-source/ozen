import UIKit

@MainActor
protocol BackgroundWorkHolding: AnyObject {
    func begin(onExpire: @escaping @MainActor () -> Void)
    func end()
}

@MainActor
final class DeviceBackgroundWork: BackgroundWorkHolding {
    private let name: String
    private var task = UIBackgroundTaskIdentifier.invalid

    init(name: String = "Ozen recording transcription") {
        self.name = name
    }

    func begin(onExpire: @escaping @MainActor () -> Void) {
        guard task == .invalid else { return }
        task = UIApplication.shared.beginBackgroundTask(withName: name) {
            MainActor.assumeIsolated { onExpire() }
        }
    }

    func end() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
}
