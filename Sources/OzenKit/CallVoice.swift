import Foundation
import Observation

/// The caller's sound on its way to the ear, 16 kHz mono. It keeps little
/// and lets the oldest go: a voice that falls behind, played late, would
/// talk over what is being said now. The numbers are Android's.
public final class CallVoiceQueue: @unchecked Sendable {
    /// Four tenths of a second.
    public static let limit = 6_400
    /// Held back at first and after a gap: the network brings the sound in
    /// uneven pieces, and a word would be chopped up. Never held back for
    /// longer than it would last.
    static let cushion = 1_600

    private let lock = NSLock()
    private var ring = [Float](repeating: 0, count: limit)
    private var first = 0
    private var count = 0
    private var flows = false
    private var waited = 0
    private var open = false

    public init() {}

    /// Closed, it takes nothing in and gives silence. Closed at first.
    public var isOpen: Bool {
        get { lock.withLock { open } }
        set {
            lock.withLock {
                guard open != newValue else { return }
                open = newValue
                (count, waited, flows) = (0, 0, false)
            }
        }
    }

    var held: Int { lock.withLock { count } }

    /// From any thread.
    public func add(_ samples: [Float]) {
        let samples = samples.suffix(Self.limit)
        lock.withLock {
            guard open else { return }
            let dropped = max(0, count + samples.count - Self.limit)
            first = (first + dropped) % Self.limit
            count -= dropped
            var end = (first + count) % Self.limit
            for sample in samples {
                ring[end] = sample.isFinite ? min(max(sample, -1), 1) : 0
                end = end + 1 == Self.limit ? 0 : end + 1
            }
            count += samples.count
        }
    }

    /// Fills the whole buffer, with silence where there is no sound. For
    /// the audio thread, which mustn't wait: nothing is allocated here, and
    /// the lock is only ever held for a copy.
    public func take(into buffer: UnsafeMutableBufferPointer<Float>) {
        lock.withLock {
            if !flows, count >= Self.cushion || (count > 0 && waited >= Self.cushion) { flows = true }
            let given = flows ? min(count, buffer.count) : 0
            for index in 0..<given {
                buffer[index] = ring[first]
                first = first + 1 == Self.limit ? 0 : first + 1
            }
            for index in given..<buffer.count { buffer[index] = 0 }
            count -= given
            if flows, given < buffer.count { (flows, waited) = (false, 0) } else if !flows, count > 0 { waited += buffer.count }
        }
    }
}

/// What `CallVoice` moves. `AVAudioInputManager` is the real one.
@MainActor
public protocol CallVoiceHardware: AnyObject {
    /// An iPad has none.
    var hasEarpiece: Bool { get }
    var voiceOutputs: [SpeakingOutput.Kind] { get }
    /// Plays what the queue holds, until told otherwise; nil for nothing.
    /// While it plays the call's sound goes to the ear and not, as Ozen's
    /// sound does otherwise, to the loudspeaker.
    func playVoice(from queue: CallVoiceQueue?, cancellingEcho: Bool)
    func useLoudspeaker(_ on: Bool)
}

/// The caller's own voice, for a person who hears some of it. It plays by
/// itself only where one person listens: the earpiece, headphones, hearing
/// aids. The loudspeaker is a choice, in Settings for every call or in the
/// call itself, because a person who can't hear it has no way of knowing
/// that everyone around them does.
///
/// So being on the loudspeaker proves no choice. Headphones that disconnect,
/// a sound of another app or one of Ozen's own can send a call there. Then
/// the voice is silent at once, the ear is asked for again, and it plays on
/// only where one person listens. Without that it stays silent.
///
/// Captions don't depend on any of this: they read the call's sound itself.
@MainActor
@Observable
public final class CallVoice {
    /// On the loudspeaker. Always what iOS says, so that it and the audio
    /// button on the iPhone's call screen never disagree. On an iPad, where
    /// that is the only place, whether the person asked for it.
    public private(set) var isAloud = false
    /// In the earpiece: the phone is held to the ear, and the screen mustn't
    /// take the cheek for a finger.
    public private(set) var isAtTheEar = false

    @ObservationIgnored public weak var hardware: (any CallVoiceHardware)?
    @ObservationIgnored public var onEar: (@MainActor (Bool) -> Void)?
    /// Read as each call begins.
    @ObservationIgnored public var setting: @MainActor () -> CallerVoice = { .ear }
    @ObservationIgnored let queue = CallVoiceQueue()
    @ObservationIgnored private var sound: CallSound?
    @ObservationIgnored private var isChosen = false
    @ObservationIgnored private var cancelsEcho = false
    @ObservationIgnored private var phoneIsSpeaking = false
    @ObservationIgnored private var hasBorrowedLoudspeaker = false
    @ObservationIgnored private var isOff = false
    /// Where Ozen itself has just sent the sound. iOS reports that later and
    /// with the reason it gives for a button, so until it has arrived, or
    /// `moveLasts` is over, a report is no person's doing.
    @ObservationIgnored private var move: (aloud: Bool, began: TimeInterval)?
    static let moveLasts = 1.0
    @ObservationIgnored private let now: @MainActor () -> TimeInterval

    public init(now: @escaping @MainActor () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) { self.now = now }

    /// The call is connected.
    public func begin(_ sound: CallSound) {
        guard self.sound !== sound else { return }
        end()
        self.sound = sound
        let setting = setting()
        isOff = setting == .off
        sound.voice = { [queue] in queue.add($0) }
        hardware?.playVoice(from: queue, cancellingEcho: false)
        if setting == .aloud, let hardware, hardware.voiceOutputs.allSatisfy({ $0 == .earpiece || $0 == .phoneSpeaker }) {
            isChosen = true
            send(aloud: true)
        }
        decide()
    }

    public func end() {
        guard let sound else { return }
        sound.voice = nil
        self.sound = nil
        if isChosen || hasBorrowedLoudspeaker { hardware?.useLoudspeaker(false) }
        (isChosen, cancelsEcho, phoneIsSpeaking, hasBorrowedLoudspeaker, isOff, move) = (false, false, false, false, false, nil)
        hardware?.playVoice(from: nil, cancellingEcho: false)
        decide()
    }

    /// Ozen's own button. A call on the iPhone's call screen has one there.
    public func setAloud(_ aloud: Bool) {
        guard sound != nil, aloud != isAloud || aloud != isChosen else { return }
        isChosen = aloud
        hasBorrowedLoudspeaker = false
        send(aloud: aloud)
        decide()
    }

    /// The sound goes somewhere else now. `byPerson` is what iOS says about
    /// a button, and about everything Ozen does itself.
    public func routeChanged(byPerson: Bool) {
        guard let hardware, sound != nil else { return }
        let isLoud = hardware.voiceOutputs.contains(.phoneSpeaker)
        if let move, move.aloud == isLoud || now() - move.began >= Self.moveLasts { self.move = nil }
        if move == nil, !hasBorrowedLoudspeaker {
            if !isLoud {
                isChosen = false
            } else if byPerson {
                isChosen = true
            } else if !isChosen, hardware.hasEarpiece {
                // A reply is being said there: after it, the ear is asked for.
                if phoneIsSpeaking { hasBorrowedLoudspeaker = true } else { send(aloud: false) }
            }
        }
        decide()
    }

    private func send(aloud: Bool) {
        move = (aloud, now())
        hardware?.useLoudspeaker(aloud)
    }

    /// The phone says a typed reply aloud. In a call the caller hears it
    /// through the microphone, so it goes to the loudspeaker, and nothing
    /// may take it out of what the microphone hears.
    public func phoneSpeaks(_ speaks: Bool) {
        guard let hardware, sound != nil, speaks != phoneIsSpeaking else { return }
        phoneIsSpeaking = speaks
        if speaks, hardware.voiceOutputs == [.earpiece] || (hardware.voiceOutputs == [.phoneSpeaker] && hardware.hasEarpiece && !isChosen) {
            hasBorrowedLoudspeaker = true
            send(aloud: true)
        } else if !speaks, hasBorrowedLoudspeaker {
            hasBorrowedLoudspeaker = false
            send(aloud: false)
        }
        decide()
    }

    private func decide() {
        let outputs = sound == nil ? [] : hardware?.voiceOutputs ?? []
        let isHeard = !phoneIsSpeaking && !outputs.isEmpty && (!isOff || isChosen)
            && outputs.allSatisfy { Self.isPrivate($0) || ($0 == .phoneSpeaker && isChosen) }
        // First the echo: the voice is never on the loudspeaker without it.
        let cancels = isHeard && outputs.contains(.phoneSpeaker)
        if cancels != cancelsEcho, sound != nil {
            cancelsEcho = cancels
            hardware?.playVoice(from: queue, cancellingEcho: cancels)
        }
        queue.isOpen = isHeard
        let isAloud = hardware?.hasEarpiece == true ? outputs.contains(.phoneSpeaker) : isChosen
        if self.isAloud != isAloud { self.isAloud = isAloud }
        let isAtTheEar = isHeard && outputs.contains(.earpiece)
        guard self.isAtTheEar != isAtTheEar else { return }
        self.isAtTheEar = isAtTheEar
        onEar?(isAtTheEar)
    }

    /// Outputs one person listens through. Many hearing aids reach the phone
    /// as ordinary Bluetooth headphones.
    private static func isPrivate(_ output: SpeakingOutput.Kind) -> Bool {
        switch output {
        case .earpiece, .bluetooth, .hearingAid, .wired: true
        case .phoneSpeaker, .car, .other: false
        }
    }
}
