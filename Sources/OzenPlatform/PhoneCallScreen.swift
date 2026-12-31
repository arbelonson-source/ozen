#if os(iOS)
import AVFoundation
import CallKit
import Foundation
import OzenKit

/// The iPhone's own call screen, through CallKit. Everything it decides is
/// in `CallRinger`; this only translates. Incoming calls, one at a time, no
/// hold and no groups: what isn't supported is refused, so iOS offers "End
/// and accept" when another call comes in, and nothing else.
@MainActor
public final class PhoneCallScreen: NSObject, SystemCallScreen {
    public weak var listener: (any SystemCallListener)?

    private let provider: CXProvider
    private let controller = CXCallController()

    /// `icon` is the button on the call screen that opens Ozen: a template
    /// image, 40 points square.
    public init(icon: Data? = nil) {
        provider = CXProvider(configuration: Self.configuration(icon: icon))
        super.init()
        provider.setDelegate(self, queue: nil)
    }

    static func configuration(icon: Data?) -> CXProviderConfiguration {
        let configuration = CXProviderConfiguration()
        configuration.maximumCallGroups = 1
        configuration.maximumCallsPerCallGroup = 1
        configuration.supportedHandleTypes = [.phoneNumber, .generic]
        configuration.supportsVideo = showsWords
        configuration.includesCallsInRecents = true
        configuration.iconTemplateImageData = icon
        return configuration
    }

    /// Whether the call says it has something to look at. Answered on a
    /// locked phone, a call with sound alone stays on the lock screen, and a
    /// person who can't hear has nothing there. For a call with a picture
    /// iOS asks for the face or the passcode and opens the app. The words
    /// are what this person sees of the caller, so the call says so, and its
    /// screen reads "video" (Apple's engineer, Developer Forums, thread
    /// 798090: what counts is what the person can see).
    static let showsWords = true

    static func update(for caller: SystemCaller) -> CXCallUpdate {
        let update = CXCallUpdate()
        if let number = caller.number {
            // No name with it: iOS fills in the one from the contacts.
            update.remoteHandle = CXHandle(type: .phoneNumber, value: number)
        } else {
            update.remoteHandle = CXHandle(type: .generic, value: caller.text)
            update.localizedCallerName = caller.text
        }
        update.hasVideo = showsWords
        update.supportsHolding = false
        update.supportsGrouping = false
        update.supportsUngrouping = false
        update.supportsDTMF = false
        return update
    }

    nonisolated static func refusal(for error: any Error) -> SystemCallRefusal {
        guard let code = (error as? CXErrorCodeIncomingCallError)?.code else { return .unavailable }
        switch code.rawValue {
        case CXErrorCodeIncomingCallError.Code.callUUIDAlreadyExists.rawValue: return .alreadyThere
        case CXErrorCodeIncomingCallError.Code.filteredByBlockList.rawValue: return .blocked
        case CXErrorCodeIncomingCallError.Code.filteredByDoNotDisturb.rawValue: return .silenced
        // Named only by newer systems: a restricted mode, a protected call
        // and people hidden from view.
        case 5, 6, 7: return .silenced
        default: return .unavailable
        }
    }

    static func reason(for end: SystemCallEnd) -> CXCallEndedReason {
        switch end {
        case .failed: .failed
        case .callerLeft: .remoteEnded
        case .unanswered: .unanswered
        case .answeredElsewhere: .answeredElsewhere
        }
    }

    static func action(for request: SystemCallRequest) -> CXCallAction {
        switch request {
        case .answer(let id): CXAnswerCallAction(call: id)
        case .end(let id): CXEndCallAction(call: id)
        case .mute(let id, let isMuted): CXSetMutedCallAction(call: id, muted: isMuted)
        }
    }

    // MARK: - SystemCallScreen

    public func ring(_ id: UUID, from caller: SystemCaller, shown: @escaping @MainActor (SystemCallRefusal?) -> Void) {
        provider.reportNewIncomingCall(with: id, update: Self.update(for: caller)) { @Sendable error in
            let refusal = error.map(Self.refusal)
            DispatchQueue.main.async { shown(refusal) }
        }
    }

    public func update(_ id: UUID, from caller: SystemCaller) {
        provider.reportCall(with: id, updated: Self.update(for: caller))
    }

    public func end(_ id: UUID, because reason: SystemCallEnd) {
        provider.reportCall(with: id, endedAt: nil, reason: Self.reason(for: reason))
    }

    public func ask(_ request: SystemCallRequest, done: @escaping @MainActor (Bool) -> Void) {
        controller.request(CXTransaction(action: Self.action(for: request))) { @Sendable error in
            let worked = error == nil
            DispatchQueue.main.async { done(worked) }
        }
    }
}

/// For what CallKit and PushKit call. They do it on the main queue, as asked
/// for in `setDelegate` and `start`, but their types don't say so, and Swift
/// stops the app when code of the main thread runs on another one. That
/// would be a call that doesn't ring, and after a few of them no push comes
/// any more. So it is never a reason to stop: the work then waits for the
/// main thread, and the system waits for it, as it does otherwise.
func onMain(_ work: @MainActor () -> Void) {
    if Thread.isMainThread { MainActor.assumeIsolated(work) } else { DispatchQueue.main.sync(execute: work) }
}

extension PhoneCallScreen: CXProviderDelegate {
    public nonisolated func providerDidReset(_ provider: CXProvider) {
        onMain { listener?.systemReset() }
    }

    public nonisolated func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
        let (id, answer) = (action.callUUID, PhoneCallAnswer(action))
        onMain {
            guard let listener else { return answer.hasFailed() }
            listener.systemAnswered(id, answer)
        }
    }

    public nonisolated func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        let id = action.callUUID
        onMain { listener?.systemEnded(id) }
        action.fulfill()
    }

    public nonisolated func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
        let (id, isMuted) = (action.callUUID, action.isMuted)
        onMain { listener?.systemMuted(id, isMuted) }
        action.fulfill()
    }

    public nonisolated func provider(_ provider: CXProvider, perform action: CXSetHeldCallAction) { action.fail() }
    public nonisolated func provider(_ provider: CXProvider, perform action: CXSetGroupCallAction) { action.fail() }
    public nonisolated func provider(_ provider: CXProvider, perform action: CXPlayDTMFCallAction) { action.fail() }
    /// Ozen never calls anyone.
    public nonisolated func provider(_ provider: CXProvider, perform action: CXStartCallAction) { action.fail() }

    public nonisolated func provider(_ provider: CXProvider, timedOutPerforming action: CXAction) {
        guard let id = (action as? CXAnswerCallAction)?.callUUID else { return }
        onMain { listener?.systemStoppedWaiting(id) }
    }

    public nonisolated func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
        onMain { listener?.systemAudio(isActive: true) }
    }

    public nonisolated func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
        onMain { listener?.systemAudio(isActive: false) }
    }
}

@MainActor
final class PhoneCallAnswer: SystemCallAnswer {
    /// Made on the main queue and used on it, by CallKit and here.
    private nonisolated(unsafe) let action: CXAnswerCallAction

    nonisolated init(_ action: CXAnswerCallAction) { self.action = action }

    private var isDone = false

    func isConnected() {
        guard !isDone, !action.isComplete else { return }
        isDone = true
        action.fulfill(withDateConnected: Date())
    }

    func hasFailed() {
        guard !isDone, !action.isComplete else { return }
        isDone = true
        action.fail()
    }
}
#endif
