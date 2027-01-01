#if os(iOS)
import AVFoundation
import Foundation
import Testing
import OzenKit
@testable import OzenPlatform

private final class Activations: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private let failingFrom: Int

    init(failingFrom: Int = .max) { self.failingFrom = failingFrom }

    var total: Int { lock.withLock { count } }

    func next() throws {
        let number = lock.withLock { () -> Int in count += 1; return count }
        if number >= failingFrom { throw NSError(domain: "FakeSession", code: 1) }
    }
}

@MainActor
private func preparedManager(_ activations: Activations) async throws -> AVAudioInputManager {
    let manager = AVAudioInputManager(
        retry: AudioReactivationRetry(delays: [0, 0, 0]),
        wait: { _ in },
        activate: { try activations.next() }
    )
    try await manager.prepareSession(preferredInputUID: nil)
    return manager
}

@Suite("AVAudioInputManager after the audio system starts over", .serialized)
@MainActor
struct AVAudioInputManagerResetTests {
    @Test("A blocked activation cannot hold the next start", .timeLimit(.minutes(1)))
    func activationDeadline() async throws {
        let gate = DispatchSemaphore(value: 0)
        let activations = Activations()
        let manager = AVAudioInputManager(retry: .standard, wait: { _ in }, activate: {
            try activations.next()
            if activations.total == 1 { _ = gate.wait(timeout: .now() + 6) }
        })
        manager.startLimit = .milliseconds(1600)
        defer { gate.signal() }
        let start = ContinuousClock.now
        await #expect(throws: (any Error).self) { try await manager.prepareSession(preferredInputUID: nil) }
        #expect(start.duration(to: .now) < .seconds(4))
        try await manager.prepareSession(preferredInputUID: nil)
        #expect(activations.total == 2)
    }

    @Test("A microphone that is always granted late still comes back")
    func lateGrant() async throws {
        let activations = Activations()
        let manager = AVAudioInputManager(retry: .standard, wait: { _ in }, activate: {
            try activations.next()
            if activations.total > 1 { Thread.sleep(forTimeInterval: 2.5) }
        })
        try await manager.prepareSession(preferredInputUID: nil)
        manager.mayRecover = { false }
        manager.rebuildAfterMediaServicesReset()
        manager.mayRecover = { true }
        #expect(await manager.reclaimSessionAfterInterruption() == false)
        for _ in 0..<50 where !manager.hasLateGrant { try await Task.sleep(for: .milliseconds(100)) }
        #expect(await manager.reclaimSessionAfterInterruption())
        #expect(activations.total == 2)
        #expect(!manager.hasLateGrant)
    }

    @Test("After the audio system starts over, a microphone granted late is used", .timeLimit(.minutes(1)))
    func lateGrantAfterReset() async throws {
        let activations = Activations()
        let manager = AVAudioInputManager(retry: AudioReactivationRetry(delays: [0, 0, 0]), wait: { _ in }, activate: {
            try activations.next()
            if activations.total > 1 { Thread.sleep(forTimeInterval: 2.5) }
        })
        try await manager.prepareSession(preferredInputUID: nil)
        manager.rebuildAfterMediaServicesReset()
        for _ in 0..<100 where manager.isRecoveringSession { try await Task.sleep(for: .milliseconds(100)) }
        #expect(manager.rebuildsAfterReset == 1)
    }

    @Test("When no request is answered Ozen says so, and goes on once one is", .timeLimit(.minutes(1)))
    func stuckMicrophone() async throws {
        let gate = DispatchSemaphore(value: 0)
        let activations = Activations()
        let manager = AVAudioInputManager(retry: .standard, wait: { _ in }, activate: {
            try activations.next()
            if activations.total <= 3 { _ = gate.wait(timeout: .now() + 20) }
        })
        manager.startLimit = .milliseconds(100)
        manager.stuckAfter = .milliseconds(200)
        var reports: [Bool] = []
        manager.onStuckChanged = { reports.append($0) }
        for _ in 1...4 {
            await #expect(throws: (any Error).self) { try await manager.prepareSession(preferredInputUID: nil) }
        }
        #expect(activations.total == 3)
        for _ in 0..<50 where !manager.isStuck { try await Task.sleep(for: .milliseconds(100)) }
        #expect(manager.isStuck)
        #expect(reports == [true])
        for _ in 1...3 { gate.signal() }
        for _ in 0..<50 where manager.isStuck { try await Task.sleep(for: .milliseconds(100)) }
        #expect(!manager.isStuck)
        #expect(reports == [true, false])
        manager.startLimit = .seconds(8)
        try await manager.prepareSession(preferredInputUID: nil)
    }

    @Test("A Stop the phone never answers is told too, and the next start works once it is", .timeLimit(.minutes(1)))
    func stuckHandBack() async throws {
        let gate = DispatchSemaphore(value: 0)
        let manager = AVAudioInputManager(
            retry: .standard, wait: { _ in }, activate: {}, deactivate: { _ = gate.wait(timeout: .now() + 20) }
        )
        manager.startLimit = .milliseconds(100)
        manager.stuckAfter = .milliseconds(200)
        try await manager.prepareSession(preferredInputUID: nil)
        manager.endSession()
        await #expect(throws: (any Error).self) { try await manager.prepareSession(preferredInputUID: nil) }
        for _ in 0..<50 where !manager.isStuck { try await Task.sleep(for: .milliseconds(100)) }
        #expect(manager.isStuck)
        gate.signal()
        for _ in 0..<50 where manager.isStuck { try await Task.sleep(for: .milliseconds(100)) }
        #expect(!manager.isStuck)
        try await manager.prepareSession(preferredInputUID: nil)
    }

    @Test("Hanging audio calls never take the threads everything else runs on", .timeLimit(.minutes(1)))
    func hangingCallsLeaveThreads() async throws {
        let gate = DispatchSemaphore(value: 0)
        let onSharedThread = Activations()
        let manager = AVAudioInputManager(retry: .standard, wait: { _ in }, activate: {
            if String(cString: __dispatch_queue_get_label(nil)) != "ozen.audio-service" { try onSharedThread.next() }
            _ = gate.wait(timeout: .now() + 20)
        })
        manager.startLimit = .milliseconds(100)
        for _ in 1...3 {
            await #expect(throws: (any Error).self) { try await manager.prepareSession(preferredInputUID: nil) }
        }
        #expect(onSharedThread.total == 0)
        for _ in 1...3 { gate.signal() }
    }

    @Test("A call the phone still reports never refuses a start")
    func startDuringReportedCall() async throws {
        let manager = AVAudioInputManager(retry: .standard, wait: { _ in }, activate: {})
        manager.mayRecover = { false }
        try await manager.prepareSession(preferredInputUID: nil)
    }

    @Test("A reset during a call waits for a free microphone before rebuilding")
    func resetDuringCall() async throws {
        let activations = Activations()
        let manager = try await preparedManager(activations)
        manager.mayRecover = { false }
        manager.rebuildAfterMediaServicesReset()
        #expect(!manager.isRecoveringSession)
        #expect(await manager.reclaimSessionAfterInterruption() == false)
        #expect(activations.total == 1)
        manager.mayRecover = { true }
        #expect(await manager.reclaimSessionAfterInterruption())
        #expect(activations.total == 2)
    }

    @Test("An end without a resume hint leaves a released session alone")
    func noResumeHint() async throws {
        let activations = Activations()
        let manager = try await preparedManager(activations)
        manager.endSession()
        var resumed: Bool?
        manager.onInterruptionEnd = { resumed = $0 }
        NotificationCenter.default.post(
            name: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance(),
            userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue]
        )
        #expect(await waitFor { resumed == false })
        #expect(activations.total == 1)
    }

    @Test("a reset sets the session up again and builds the engine again", .timeLimit(.minutes(1)))
    func resetRebuilds() async throws {
        let activations = Activations()
        let manager = try await preparedManager(activations)
        #expect(activations.total == 1)

        NotificationCenter.default.post(name: AVAudioSession.mediaServicesWereResetNotification, object: nil)

        #expect(await waitFor { manager.rebuildsAfterReset == 1 })
        #expect(activations.total == 2)
    }

    @Test("a session that is slow to come back is asked for again, and the rebuild waits for it", .timeLimit(.minutes(1)))
    func slowSessionIsRetried() async throws {
        let activations = Activations()
        let manager = AVAudioInputManager(
            retry: AudioReactivationRetry(delays: [0, 0, 0]),
            wait: { _ in },
            activate: { try activations.next(); if activations.total == 2 { throw NSError(domain: "FakeSession", code: 1) } }
        )
        try await manager.prepareSession(preferredInputUID: nil)

        NotificationCenter.default.post(name: AVAudioSession.mediaServicesWereResetNotification, object: nil)

        #expect(await waitFor { manager.rebuildsAfterReset == 1 })
        #expect(activations.total == 3)
    }

    @Test("a session that never comes back loses the capture", .timeLimit(.minutes(1)))
    func neverBackLosesCapture() async throws {
        let activations = Activations(failingFrom: 2)
        let manager = try await preparedManager(activations)
        try manager.openCaptureWithoutEngine()
        var lost = 0
        manager.onCaptureLost = { lost += 1 }

        NotificationCenter.default.post(name: AVAudioSession.mediaServicesWereResetNotification, object: nil)

        #expect(await waitFor { lost == 1 })
        #expect(manager.rebuildsAfterReset == 0)
        #expect(activations.total == 5)
    }

    @Test("a capture that really started keeps its tap, so a session that never comes back still loses it", .timeLimit(.minutes(1)), .enabled(if: ProcessInfo.processInfo.environment["OZEN_AUDIO_HARDWARE_TESTS"] != nil))
    func neverBackLosesRealCapture() async throws {
        let activations = Activations(failingFrom: 2)
        let manager = try await preparedManager(activations)
        _ = try manager.startCapture()
        var lost = 0
        manager.onCaptureLost = { lost += 1 }

        NotificationCenter.default.post(name: AVAudioSession.mediaServicesWereResetNotification, object: nil)

        #expect(await waitFor { lost == 1 })
        #expect(manager.rebuildsAfterReset == 0)
        manager.stopCapture()
    }

    @Test("while a reset is being recovered the manager says so, and says so no longer afterwards", .timeLimit(.minutes(1)))
    func reportsRecoveryInProgress() async throws {
        let activations = Activations()
        let manager = AVAudioInputManager(
            retry: AudioReactivationRetry(delays: [0.3]),
            wait: { _ in try? await Task.sleep(for: .seconds(0.3)) },
            activate: { try activations.next(); if activations.total == 2 { throw NSError(domain: "FakeSession", code: 1) } }
        )
        try await manager.prepareSession(preferredInputUID: nil)
        #expect(!manager.isRecoveringSession)

        NotificationCenter.default.post(name: AVAudioSession.mediaServicesWereResetNotification, object: nil)

        #expect(await waitFor { manager.isRecoveringSession })
        #expect(await waitFor { manager.rebuildsAfterReset == 1 })
        #expect(await waitFor { !manager.isRecoveringSession })
    }

    @Test("stopping the capture cancels a late rebuild, so it cannot cut a fresh capture", .timeLimit(.minutes(1)))
    func stopCancelsTheRebuild() async throws {
        let activations = Activations()
        let manager = AVAudioInputManager(
            retry: AudioReactivationRetry(delays: [0.5, 0.5]),
            wait: { _ in try? await Task.sleep(for: .seconds(0.5)) },
            activate: { try activations.next(); if activations.total == 2 { throw NSError(domain: "FakeSession", code: 1) } }
        )
        try await manager.prepareSession(preferredInputUID: nil)
        NotificationCenter.default.post(name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
        #expect(await waitFor { manager.isRecoveringSession })

        manager.stopCapture()
        try await Task.sleep(for: .seconds(1.5))

        #expect(manager.rebuildsAfterReset == 0)
        #expect(activations.total == 2)
        #expect(!manager.isRecoveringSession)
    }

    @Test("a reset with nothing prepared does nothing", .timeLimit(.minutes(1)))
    func idleResetIsIgnored() async throws {
        let activations = Activations()
        let manager = try await preparedManager(activations)
        manager.endSession()

        NotificationCenter.default.post(name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
        try await Task.sleep(for: .milliseconds(300))

        #expect(manager.rebuildsAfterReset == 0)
        #expect(activations.total == 1)
    }
}

@MainActor
private func waitFor(_ condition: @MainActor () -> Bool) async -> Bool {
    for _ in 0..<100 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(50))
    }
    return condition()
}
#endif
