import OzenKit
import OzenPlatform
import UIKit

@MainActor
final class PhoneRinging {
    struct Surroundings {
        var takesCalls: @MainActor () -> Bool
        var callerText: @MainActor (IncomingCall) -> String
        var lockScreenCaptionsShow: @MainActor () -> Bool
        var newestWords: @MainActor () -> String?
        var callRings: @MainActor () -> Void = {}
        var isAnotherCallOn: @MainActor () -> Bool = { false }
        var isInFront: @MainActor () -> Bool
        var post: @MainActor (AlertNotificationContent) -> Void
        var withdraw: @MainActor (String) -> Void
    }

    let ringer: CallRinger
    private let outside: CallWordsOutside
    private let staysAwake: any BackgroundWorkHolding
    private let callRings: @MainActor () -> Void

    init(
        line: any CallLine,
        turn: CallSessionTurn,
        screen: any SystemCallScreen,
        pushes: any CallPushes,
        around: Surroundings,
        staysAwake: any BackgroundWorkHolding = DeviceBackgroundWork(name: "Ozen incoming call")
    ) {
        ringer = CallRinger(
            line: line, screen: screen, pushes: pushes, turn: turn,
            takesCalls: around.takesCalls,
            caller: { SystemCaller(number: CallerNumber.forContacts($0.from), text: around.callerText($0)) },
            isAnotherCallOn: around.isAnotherCallOn
        )
        outside = CallWordsOutside(.init(
            isInFront: around.isInFront, isShownElsewhere: around.lockScreenCaptionsShow,
            words: around.newestWords, post: around.post, withdraw: around.withdraw
        ))
        self.staysAwake = staysAwake
        callRings = around.callRings
        let next = line.onPhaseChange
        line.onPhaseChange = { [weak self] phase in
            next?(phase)
            self?.changed(to: phase)
        }
        ringer.settingsChanged()
    }

    convenience init(line: any CallLine, audio: AVAudioInputManager, phoneCalls: PhoneCallMonitor?, around: Surroundings) {
        var around = around
        around.isAnotherCallOn = { [weak phoneCalls] in phoneCalls?.isAnotherCallAnswered ?? false }
        audio.isAnotherCallOn = around.isAnotherCallOn
        self.init(
            line: line, turn: audio.callTurn,
            screen: PhoneCallScreen(icon: Self.icon), pushes: PhoneCallPushes(), around: around
        )
        phoneCalls?.ownCalls = { [weak ringer] in ringer?.screenCalls ?? [] }
        phoneCalls?.onAnswered = { [weak audio] in audio?.anotherCallWasAnswered() }
    }

    func settingsChanged() { ringer.settingsChanged() }

    func appCameToFront() { outside.cameToFront() }

    private func changed(to phase: CallPhase) {
        switch phase {
        case .ringing:
            staysAwake.begin { [weak self] in self?.staysAwake.end() }
            callRings()
        case .connecting:
            break
        case .connected:
            staysAwake.end()
            if ringer.ringsOnThePhone { outside.callConnected() }
        case .idle, .ended:
            staysAwake.end()
            outside.callOver()
        }
    }

    static var icon: Data? {
        let size = CGSize(width: 40, height: 40)
        let symbol = UIImage(systemName: "captions.bubble.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 28))
        return UIGraphicsImageRenderer(size: size).pngData { _ in
            guard let symbol else { return }
            let scale = min(size.width / symbol.size.width, size.height / symbol.size.height, 1)
            let drawn = CGSize(width: symbol.size.width * scale, height: symbol.size.height * scale)
            symbol.withTintColor(.black).draw(in: CGRect(
                x: (size.width - drawn.width) / 2, y: (size.height - drawn.height) / 2, width: drawn.width, height: drawn.height
            ))
        }
    }
}
