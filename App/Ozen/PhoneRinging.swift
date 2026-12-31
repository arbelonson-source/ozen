import OzenKit
import OzenPlatform
import UIKit

@MainActor
final class PhoneRinging {
    struct Surroundings {
        var takesCalls: @MainActor () -> Bool
        var callerText: @MainActor (IncomingCall) -> String
        var newestWords: @MainActor () -> String?
        var callerVoice: @MainActor () -> CallerVoice = { .ear }
        var callRings: @MainActor () -> Void = {}
        var isAnotherCallOn: @MainActor () -> Bool = { false }
        var isInFront: @MainActor () -> Bool
        var computer: @MainActor () async -> CallComputer? = { nil }
        var post: @MainActor (AlertNotificationContent) -> Void
        var withdraw: @MainActor (String) -> Void
    }

    let ringer: CallRinger
    let voice: CallVoice?
    private let outside: CallWordsOutside
    private let staysAwake: any BackgroundWorkHolding
    private let callRings: @MainActor () -> Void
    private let computer: @MainActor () async -> CallComputer?
    private let farewell: CallFarewell?
    private var askingForComputer: Task<Void, Never>?

    init(
        line: any CallLine,
        turn: CallSessionTurn,
        screen: any SystemCallScreen,
        pushes: any CallPushes,
        around: Surroundings,
        staysAwake: any BackgroundWorkHolding = DeviceBackgroundWork(name: "Ozen incoming call"),
        farewell: CallFarewell? = nil,
        voice: CallVoice? = nil,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        ringer = CallRinger(
            line: line, screen: screen, pushes: pushes, turn: turn,
            takesCalls: around.takesCalls,
            caller: { SystemCaller(number: CallerNumber.forContacts($0.from), text: around.callerText($0)) },
            isAnotherCallOn: around.isAnotherCallOn,
            sleep: sleep
        )
        outside = CallWordsOutside(.init(
            isInFront: around.isInFront, words: around.newestWords, post: around.post, withdraw: around.withdraw
        ), sleep: sleep)
        self.staysAwake = staysAwake
        callRings = around.callRings
        computer = around.computer
        self.farewell = farewell
        self.voice = voice
        voice?.setting = around.callerVoice
        (line as? HomeCallLine)?.onComputerKnows = { [farewell] in farewell?.computerKnows($0, pushToken: $1, sandbox: $2) }
        let next = line.onPhaseChange
        line.onPhaseChange = { [weak self, weak line] phase in
            // Before the captions open the microphone: the voice needs the same engine.
            if phase.isConnected, let sound = line?.sound { self?.voice?.begin(sound) }
            next?(phase)
            self?.changed(to: phase)
        }
        settingsChanged()
    }

    convenience init(line: any CallLine, audio: AVAudioInputManager, phoneCalls: PhoneCallMonitor?, around: Surroundings) {
        var around = around
        around.isAnotherCallOn = { [weak phoneCalls] in phoneCalls?.isAnotherCallAnswered ?? false }
        audio.isAnotherCallOn = around.isAnotherCallOn
        self.init(
            line: line, turn: audio.callTurn,
            screen: PhoneCallScreen(icon: Self.icon), pushes: PhoneCallPushes(), around: around,
            farewell: CallFarewell(connector: URLSessionHomeServerConnector(), client: LiveCaptionViewModel.homeServerClient, load: CallFarewellStore.load, save: CallFarewellStore.save),
            voice: audio.callVoice
        )
        // Held to the ear, the screen would take the cheek for a finger, and one tap hangs up.
        audio.callVoice.onEar = { UIDevice.current.isProximityMonitoringEnabled = $0 }
        phoneCalls?.ownCalls = { [weak ringer] in ringer?.screenCalls ?? [] }
        phoneCalls?.onAnswered = { [weak audio, weak ringer] in
            audio?.anotherCallWasAnswered()
            ringer?.anotherCallWasAnswered()
        }
    }

    func settingsChanged() {
        ringer.settingsChanged()
        askingForComputer?.cancel()
        guard ringer.isRegistered else {
            farewell?.callsAreOff()
            return
        }
        askingForComputer = Task { [weak self, computer] in
            guard let computer = await computer(), !Task.isCancelled else { return }
            self?.farewell?.computerIs(computer)
        }
    }

    func appCameToFront() {
        outside.cameToFront()
        farewell?.tryNow()
    }

    private func changed(to phase: CallPhase) {
        switch phase {
        case .ringing:
            staysAwake.begin { [weak self] in self?.staysAwake.end() }
            callRings()
            // Perhaps a computer that isn't in use any more woke the phone.
            farewell?.tryNow()
        case .connecting:
            if ringer.ringsOnThePhone { outside.callAnswered() }
        case .connected:
            staysAwake.end()
            if ringer.ringsOnThePhone { outside.callAnswered() }
        case .idle, .ended:
            staysAwake.end()
            voice?.end()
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
