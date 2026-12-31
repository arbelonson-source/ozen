import AVFoundation
import OzenKit

@MainActor
public enum SpeakingOutputRoute {
    private static let speaker = ReplySpeakerOverride { port in
        let session = AVAudioSession.sharedInstance()
        switch port {
        case .speaker:
            guard (try? session.setActive(true)) != nil else { return false }
            return (try? session.overrideOutputAudioPort(.speaker)) != nil
        case .system:
            guard session.currentRoute.outputs.allSatisfy({ $0.portType == .builtInSpeaker }) else { return true }
            return (try? session.overrideOutputAudioPort(.none)) != nil
        }
    }

    static var isOverridingSpeaker: Bool { speaker.isOverriding }

    nonisolated(unsafe) private static var routeObserver: NSObjectProtocol?

    public static var pendingChoice: Bool { speaker.pending }

    public static func cancelPendingChoice() {
        speaker.cancelPendingChoice()
    }

    public static func outputs() -> [SpeakingOutput] {
        startWatchingDevices()
        if speaker.requested && !speaker.pending { return [SpeakingOutput(kind: .phoneSpeaker, name: "")] }
        return AVAudioSession.sharedInstance().currentRoute.outputs.map {
            SpeakingOutput(kind: kind(of: $0), name: $0.portName)
        }
    }

    public static func settleSeconds() -> Double {
        let session = AVAudioSession.sharedInstance()
        let kinds = session.currentRoute.outputs.map(kind(of:))
        let kind = ReplySettle.routeKind(of: kinds)
        let onDevice = kind == .phoneSpeaker || kind == .earpiece
        let latency = onDevice ? nil : Int((session.outputLatency * 1_000).rounded())
        return ReplySettle.seconds(spoken: true, kind: kind, latencyMillis: latency)
    }

    @discardableResult
    public static func useSpeaker(whenAccepted: @escaping @MainActor () -> Void = {}) -> Bool {
        startWatchingDevices()
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        speaker.choose(outputs: Set(outputs.map(\.uid)), whenAccepted: whenAccepted)
        return speaker.isOverriding
    }

    static func restoreIfIdle() {
        speaker.restoreIfIdle()
    }

    private static func setPlayingCategory(_ session: AVAudioSession) {
        guard session.category != .playAndRecord else { return }
        try? session.setCategory(
            .playAndRecord,
            mode: .default,
            options: [.bluetoothHandsFree, .allowBluetoothA2DP, .defaultToSpeaker]
        )
    }

    static var onSpeaking: (@MainActor (Bool) -> Void)?
    private static var speakingGeneration: Int?

    static func prepareToSpeak(generation: Int) {
        speakingGeneration = generation
        onSpeaking?(true)
        checkRoute(devicesChanged: false)
        setPlayingCategory(AVAudioSession.sharedInstance())
        speaker.begin(generation: generation)
    }

    public static func finishSpeaking(generation: Int) {
        speaker.end(generation: generation)
        guard speakingGeneration == generation else { return }
        speakingGeneration = nil
        onSpeaking?(false)
    }

    static func kind(of port: AVAudioSessionPortDescription) -> SpeakingOutput.Kind {
        switch port.portType {
        case .builtInSpeaker: return .phoneSpeaker
        case .builtInReceiver: return .earpiece
        case .bluetoothA2DP, .bluetoothHFP, .bluetoothLE:
            return AudioPortType.of(connection: .bluetooth, name: port.portName) == .hearingAid ? .hearingAid : .bluetooth
        case .headphones, .headsetMic: return .wired
        case .carAudio: return .car
        default: return .other
        }
    }

    private static func checkRoute(devicesChanged: Bool) {
        guard speaker.requested || speaker.isOverriding else { return }
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        speaker.routeChanged(
            devicesChanged: devicesChanged,
            outputs: Set(outputs.map(\.uid)),
            onSpeaker: outputs.contains { $0.portType == .builtInSpeaker }
        )
    }

    private static func startWatchingDevices() {
        guard routeObserver == nil else { return }
        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { note in
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            let reason = raw.flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
            let devicesChanged = reason == .newDeviceAvailable || reason == .oldDeviceUnavailable
            MainActor.assumeIsolated { checkRoute(devicesChanged: devicesChanged) }
        }
    }
}
