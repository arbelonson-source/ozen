#if os(iOS)
import AVFoundation
import CallKit
import Foundation
import ObjectiveC
import PushKit
import Testing
@testable import OzenKit
@testable import OzenPlatform

/// Swift stops the app when code of the main thread is called on another
/// one, and doesn't warn, because Apple's types don't say which thread they
/// use. Here that would be a call that doesn't ring, and after a few of them
/// no push arrives any more. So each of these is called as iOS does it,
/// through Objective-C, on the main thread and on another.
@Suite("What Apple calls back during a call", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct AppleCallbackTests {
    /// What arrived, and whether it was on the main thread.
    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [String] = []
        var all: [String] { lock.withLock { entries } }
        func add(_ entry: String) {
            let entry = Thread.isMainThread ? entry : entry + " (on another thread)"
            lock.withLock { entries.append(entry) }
        }
    }

    private final class Listener: SystemCallListener {
        let log: Log
        init(_ log: Log) { self.log = log }
        func systemAnswered(_ id: UUID, _ answer: any SystemCallAnswer) { log.add("answered") }
        func systemEnded(_ id: UUID) { log.add("ended") }
        func systemMuted(_ id: UUID, _ isMuted: Bool) { log.add("muted") }
        func systemStoppedWaiting(_ id: UUID) { log.add("stopped waiting") }
        func systemReset() { log.add("reset") }
        func systemAudio(isActive: Bool) { log.add(isActive ? "active" : "inactive") }
    }

    private final class Address: PKPushCredentials {
        override var token: Data { Data([0x00, 0xAB]) }
    }

    private final class Push: PKPushPayload {
        override var dictionaryPayload: [AnyHashable: Any] { ["call": "a", "from": "0501234567"] }
    }

    private let log = Log()

    private func call(onMain: Bool, _ work: @escaping @Sendable () -> Void) async {
        guard !onMain else { return work() }
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                work()
                done.resume()
            }
        }
    }

    @Test(arguments: [true, false]) func theCallScreen(onMain: Bool) async {
        let screen = PhoneCallScreen()
        let listener = Listener(log)
        screen.listener = listener
        nonisolated(unsafe) let delegate: any CXProviderDelegate = screen
        nonisolated(unsafe) let provider = CXProvider(configuration: CXProviderConfiguration())
        await call(onMain: onMain) {
            let id = UUID()
            delegate.provider?(provider, perform: CXAnswerCallAction(call: id))
            delegate.provider?(provider, perform: CXSetMutedCallAction(call: id, muted: true))
            delegate.provider?(provider, didActivate: AVAudioSession.sharedInstance())
            delegate.provider?(provider, didDeactivate: AVAudioSession.sharedInstance())
            delegate.provider?(provider, timedOutPerforming: CXAnswerCallAction(call: id))
            delegate.provider?(provider, perform: CXEndCallAction(call: id))
            delegate.providerDidReset(provider)
            delegate.provider?(provider, perform: CXSetHeldCallAction(call: id, onHold: true))
            delegate.provider?(provider, perform: CXSetGroupCallAction(call: id, callUUIDToGroupWith: nil))
            delegate.provider?(provider, perform: CXPlayDTMFCallAction(call: id, digits: "1", type: .singleTone))
            delegate.provider?(provider, perform: CXStartCallAction(call: id, handle: CXHandle(type: .generic, value: "x")))
        }
        #expect(log.all == ["answered", "muted", "active", "inactive", "stopped waiting", "ended", "reset"], "in order, none lost")
    }

    @Test(arguments: [true, false]) func thePushes(onMain: Bool) async {
        let pushes = PhoneCallPushes(isSandbox: true)
        pushes.onToken = { [log] token, _ in log.add("token \(token ?? "gone")") }
        pushes.onPush = { [log] push, mustReport, handled in
            log.add("push \(push.call ?? "") \(mustReport)")
            handled()
        }
        nonisolated(unsafe) let delegate: any PKPushRegistryDelegate = pushes
        nonisolated(unsafe) let registry = PKPushRegistry(queue: .main)
        await call(onMain: onMain) { [log] in
            delegate.pushRegistry(registry, didUpdate: Address(), for: .voIP)
            delegate.pushRegistry?(registry, didReceiveIncomingPushWith: Push(), for: .voIP) { log.add("handled") }
            #expect(log.all.last == "handled", "iOS wants the call before it gets its thread back")
            delegate.pushRegistry?(registry, didInvalidatePushTokenFor: .voIP)
        }
        #expect(log.all == ["token 00ab", "push a true", "handled", "token gone"])
    }

    /// The blocks are given to CallKit itself here, which calls them on a
    /// queue of its own. What it answers depends on how the app is signed.
    @Test func whatCallKitAnswers() async {
        let screen = PhoneCallScreen()
        let id = UUID()
        screen.ring(id, from: SystemCaller(number: "0501234567")) { [log] _ in log.add("said") }
        #expect(await eventually { log.all == ["said"] })
        screen.end(id, because: .callerLeft)
        screen.ask(.end(UUID())) { [log] worked in log.add("asked \(worked)") }
        #expect(await eventually { log.all == ["said", "asked false"] }, "\(log.all)")
    }

    @Test(arguments: [true, false]) func theCallsOfOtherApps(onMain: Bool) async throws {
        let monitor = PhoneCallMonitor()
        monitor.ownCalls = { [log] in
            log.add("read again")
            return []
        }
        nonisolated(unsafe) let delegate: any CXCallObserverDelegate = monitor.delegate
        nonisolated(unsafe) let observer = CXCallObserver()
        nonisolated(unsafe) let other = try #require(class_createInstance(CXCall.self, 0) as? CXCall)
        await call(onMain: onMain) { delegate.callObserver(observer, callChanged: other) }
        #expect(await eventually { !log.all.isEmpty })
        #expect(Set(log.all) == ["read again"])
    }

    @Test(arguments: [true, false]) func theMicrophonesNotifications(onMain: Bool) async throws {
        let manager = AVAudioInputManager(retry: AudioReactivationRetry(delays: [0, 0]), wait: { _ in }, activate: {}, deactivate: { _ in })
        manager.standIn = .init { [log] _ in log.add("engine") }
        manager.onInterruption = { [log] in log.add($0 ? "cut" : "back") }
        try await manager.prepareSession(preferredInputUID: nil)
        try manager.openCaptureWithoutEngine()
        await call(onMain: onMain) {
            let center = NotificationCenter.default, session = AVAudioSession.sharedInstance()
            center.post(name: AVAudioSession.routeChangeNotification, object: session, userInfo: [
                AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.newDeviceAvailable.rawValue,
            ])
            center.post(name: AVAudioSession.interruptionNotification, object: session, userInfo: [
                AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue,
            ])
        }
        #expect(await eventually { log.all.contains("cut") })
        #expect(!log.all.contains { $0.hasSuffix("thread)") })
        manager.stopCapture()
    }

    @Test(arguments: [true, false]) func theMicrophonesSound(onMain: Bool) async throws {
        let manager = AVAudioInputManager(retry: AudioReactivationRetry(delays: [0, 0]), wait: { _ in }, activate: {}, deactivate: { _ in })
        manager.standIn = .init { _ in }
        try await manager.prepareSession(preferredInputUID: nil)
        var room = try manager.startTimedCapture().makeAsyncIterator()
        nonisolated(unsafe) let heard = try #require(manager.tapBlock)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        nonisolated(unsafe) let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_800))
        buffer.frameLength = 4_800
        await call(onMain: onMain) { heard(buffer, AVAudioTime(hostTime: mach_absolute_time())) }
        let chunk = await room.next()
        #expect(chunk?.samples.isEmpty == false && chunk?.began != nil)
        manager.stopCapture()
    }

    /// Through a real engine, which plays into memory here: the block runs
    /// on the audio thread, and the voice comes out as it went in.
    @Test(arguments: [true, false]) func theCallersVoice(onMain: Bool) async throws {
        let queue = CallVoiceQueue()
        queue.isOpen = true
        nonisolated(unsafe) let engine = AVAudioEngine()
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4_096)
        #expect(CallVoiceNode.join(engine, queue, cancellingEcho: false))
        try engine.start()
        queue.add([Float](repeating: 0.25, count: 3_200))
        nonisolated(unsafe) let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_096))
        await call(onMain: onMain) { [log] in
            for part in 0..<4 {
                #expect((try? engine.renderOffline(4_096, to: buffer)) == .success)
                let loudest = (0..<Int(buffer.frameLength)).map { abs(buffer.floatChannelData?[0][$0] ?? 0) }.max() ?? 0
                if part == 1 { #expect(abs(loudest - 0.25) < 0.05, "\(loudest)") }
                if part == 3 { #expect(loudest < 0.01, "silence after the last word") }
            }
            log.add("played")
        }
        #expect(log.all.count == 1)
        engine.stop()
    }

    #if compiler(>=6.3)
    @available(iOS 26.4, *)
    private final class Insists: PKVoIPPushMetadata {
        override var mustReport: Bool { true }
    }

    @Test(arguments: [true, false]) func theNewerPushes(onMain: Bool) async {
        guard #available(iOS 26.4, *) else { return }
        let pushes = PhoneCallPushes(isSandbox: true)
        pushes.onPush = { [log] push, mustReport, handled in
            log.add("push \(push.call ?? "") \(mustReport)")
            handled()
        }
        nonisolated(unsafe) let delegate: any PKPushRegistryDelegate = pushes
        nonisolated(unsafe) let registry = PKPushRegistry(queue: .main)
        await call(onMain: onMain) { [log] in
            delegate.pushRegistry?(registry, didReceiveIncomingVoIPPushWith: Push(), metadata: Insists()) { log.add("handled") }
            #expect(log.all.last == "handled")
        }
        #expect(log.all == ["push a true", "handled"])
    }
    #endif
}
#endif
