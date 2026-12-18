import Foundation

public protocol TorchLight: AnyObject {
    @MainActor func set(_ on: Bool) -> Bool
}

public enum TorchFlash {
    public struct Step: Sendable, Equatable {
        public let onSeconds: Double
        public let offSeconds: Double

        public init(onSeconds: Double, offSeconds: Double) {
            self.onSeconds = onSeconds
            self.offSeconds = offSeconds
        }
    }

    public static func pattern(for importance: SoundEvent.Importance, reduceMotion: Bool) -> [Step]? {
        switch importance {
        case .critical:
            return reduceMotion
                ? Array(repeating: Step(onSeconds: 2, offSeconds: 1.5), count: 3)
                : Array(repeating: Step(onSeconds: 0.7, offSeconds: 0.5), count: 8)
        case .high:
            return reduceMotion
                ? Array(repeating: Step(onSeconds: 1.5, offSeconds: 1.5), count: 2)
                : (0..<4).flatMap { _ in [Step(onSeconds: 0.2, offSeconds: 0.3), Step(onSeconds: 0.2, offSeconds: 1.8)] }
        case .medium, .low:
            return nil
        }
    }

    public static func mayFlash(isOn: Bool, appIsActive: Bool) -> Bool {
        isOn && appIsActive
    }

    public static func shouldFlash(isOn: Bool, importance: SoundEvent.Importance) -> Bool {
        isOn && importance == .critical
    }
}

@MainActor
public final class TorchRunner {
    private let light: any TorchLight
    private let sleep: (Double) async throws -> Void
    private var task: Task<Void, Never>?
    private var running: SoundEvent.Importance?

    public init(light: any TorchLight, sleep: @escaping (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) {
        self.light = light
        self.sleep = sleep
    }

    public var isRunning: Bool { running != nil }

    @discardableResult
    public func run(_ steps: [TorchFlash.Step], importance: SoundEvent.Importance, onRefused: @escaping () -> Void = {}) -> Bool {
        guard AlertFlash.takesOver(from: running, with: importance, reduceMotion: false) else { return false }
        let previous = task
        previous?.cancel()
        running = importance
        let light = light
        let sleep = sleep
        task = Task { [weak self] in
            await previous?.value
            var lit = false
            defer {
                if lit { Self.turnOff(light) }
                if !Task.isCancelled { self?.running = nil }
            }
            for step in steps {
                if Task.isCancelled { return }
                guard light.set(true) else {
                    onRefused()
                    return
                }
                lit = true
                try? await sleep(step.onSeconds)
                lit = !Self.turnOff(light)
                if Task.isCancelled { return }
                try? await sleep(step.offSeconds)
            }
        }
        return true
    }

    @discardableResult
    private static func turnOff(_ light: any TorchLight) -> Bool {
        for _ in 0..<3 where light.set(false) { return true }
        return false
    }

    public func stop() {
        task?.cancel()
        running = nil
        Self.turnOff(light)
    }

    public func finished() async {
        await task?.value
    }
}
