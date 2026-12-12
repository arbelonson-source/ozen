// Scripted stand-ins for the microphone, the three speech engines, the voice
// model, the sound classifier and the network, so the real CaptionPipeline can
// run for hours on Linux. The audio is synthetic but paced in real time.
import Foundation
import OzenKit

struct Noise: RandomNumberGenerator, Sendable {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

let sampleRate = 16_000
let chunkSamples = 1_600
let voicePitches: [Float] = [120, 190, 280]

struct Talk: Sendable {
    var random = Noise(state: 7)
    private var speaking = false
    private var left = 0
    private var voice = 0
    private var position = 0

    mutating func chunk() -> [Float] {
        if left <= 0 {
            speaking.toggle()
            if speaking {
                left = Int.random(in: 15...60, using: &random)
                if Int.random(in: 0..<3, using: &random) == 0 { voice = Int.random(in: 0..<voicePitches.count, using: &random) }
            } else {
                left = Int.random(in: 0..<25, using: &random) == 0
                    ? Int.random(in: 150...400, using: &random)
                    : Int.random(in: 8...30, using: &random)
            }
        }
        left -= 1
        var out = [Float](repeating: 0, count: chunkSamples)
        for i in 0..<chunkSamples {
            out[i] = Float.random(in: -0.003...0.003, using: &random)
            if speaking {
                let t = Float(position + i) / Float(sampleRate)
                let syllable = 0.55 + 0.45 * sin(2 * .pi * 4 * t)
                let pitch = 2 * Float.pi * voicePitches[voice]
                out[i] += syllable * (0.18 * sin(pitch * t) + 0.07 * sin(2 * pitch * t))
            }
        }
        position += chunkSamples
        return out
    }
}

@MainActor
final class SoakMicrophone: AudioCapturing {
    var availableInputs = [
        AudioInputDescriptor(uid: "builtin", portName: "iPhone Microphone", portType: .builtInMic),
        AudioInputDescriptor(uid: "usb", portName: "USB Microphone", portType: .usb),
    ]
    var selectedInputUID: String? = "builtin"
    var inputLevel: Float = 0.1
    var onInputsChanged: (@MainActor () -> Void)?
    var onCaptureLost: (@MainActor () -> Void)?
    private var talk = Talk()
    private var feeder: Task<Void, Never>?
    private var continuation: AsyncStream<[Float]>.Continuation?
    private(set) var captures = 0

    func requestPermission() async -> AudioPermission { .granted }
    func prepareSession(preferredInputUID: String?) async throws {}

    func startCapture() throws -> AsyncStream<[Float]> {
        stopCapture()
        captures += 1
        let (stream, continuation) = AsyncStream<[Float]>.makeStream()
        self.continuation = continuation
        feeder = Task { [weak self] in
            var due = ContinuousClock.now
            while !Task.isCancelled {
                guard let self else { return }
                self.continuation?.yield(self.talk.chunk())
                due += .milliseconds(100)
                try? await Task.sleep(until: due, clock: .continuous)
            }
        }
        return stream
    }

    func stopCapture() {
        feeder?.cancel()
        feeder = nil
        continuation?.finish()
        continuation = nil
    }

    func selectInput(uid: String) throws { selectedInputUID = uid }
    func refreshInputs() {}
}

final class Services: @unchecked Sendable {
    private let lock = NSLock()
    private var down: Set<TranscriptionEngineKind> = []
    private var streams: [UUID: (TranscriptionEngineKind, AsyncThrowingStream<TranscriptToken, Error>.Continuation)] = [:]
    private var engines: [() -> SoakEngine?] = []
    private(set) var built = 0
    private(set) var streamsOpened = 0
    private var generatedFinals = 0
    private var engineChanges = 0
    private var peakStreams = 0
    private var lastEngine: TranscriptionEngineKind?

    var enginesAlive: Int { lock.withLock { engines.filter { $0() != nil }.count } }
    var streamsOpen: Int { lock.withLock { streams.count } }
    var totals: (generatedFinals: Int, engineChanges: Int, openStreams: Int, peakStreams: Int) {
        lock.withLock { (generatedFinals, engineChanges, streams.count, peakStreams) }
    }

    func generatedFinal() { lock.withLock { generatedFinals += 1 } }

    func add(_ engine: SoakEngine) {
        lock.withLock {
            built += 1
            engines.removeAll { $0() == nil }
            engines.append { [weak engine] in engine }
        }
    }

    func isDown(_ kind: TranscriptionEngineKind) -> Bool { lock.withLock { down.contains(kind) } }

    func opened(_ id: UUID, _ kind: TranscriptionEngineKind, _ continuation: AsyncThrowingStream<TranscriptToken, Error>.Continuation) -> Int {
        lock.withLock {
            streamsOpened += 1
            if let lastEngine, lastEngine != kind { engineChanges += 1 }
            lastEngine = kind
            streams[id] = (kind, continuation)
            peakStreams = max(peakStreams, streams.count)
            return streamsOpened
        }
    }

    func closed(_ id: UUID) { lock.withLock { streams[id] = nil } }

    static func failure(_ kind: TranscriptionEngineKind) -> EngineUnavailability {
        switch kind {
        case .cloud: EngineUnavailability(kind: .noInternet, detail: "soak: no internet")
        case .homeServer: EngineUnavailability(kind: .homeServerUnreachable, detail: "soak: computer asleep")
        default: EngineUnavailability(kind: .temporarilyUnavailable, detail: "soak: model stopped")
        }
    }

    func drop(_ kind: TranscriptionEngineKind) {
        let hit = lock.withLock {
            down.insert(kind)
            return streams.values.filter { $0.0 == kind }.map(\.1)
        }
        hit.forEach { $0.finish(throwing: Self.failure(kind)) }
    }

    func restore(_ kind: TranscriptionEngineKind) { _ = lock.withLock { down.remove(kind) } }
}

let words = [
    "שלום", "מה", "נשמע", "היום", "אמא", "רופא", "תרופה", "מחר", "בבוקר", "קפה", "בבית", "ילדים",
    "the", "doctor", "said", "twice", "a", "day", "after", "lunch", "call", "me", "at", "seven",
    "050", "1234567", "15", "ביולי", "תודה", "רבה", "בסדר", "גמור",
]

final class SoakEngine: TranscriptionEngine, @unchecked Sendable {
    let kind: TranscriptionEngineKind
    private let services: Services

    init(kind: TranscriptionEngineKind, services: Services) {
        self.kind = kind
        self.services = services
        services.add(self)
    }

    func prepare(languageCode: String, progress: @escaping @Sendable (EnginePreparationProgress) -> Void) async -> EngineAvailability {
        progress(EnginePreparationProgress(stage: .loadingModel))
        try? await Task.sleep(for: .milliseconds(200))
        return services.isDown(kind) ? .unavailable(Services.failure(kind)) : .available
    }

    func stream(languageCode: String, audio: AsyncStream<[Float]>) -> AsyncThrowingStream<TranscriptToken, Error> {
        let id = UUID()
        let services = services
        let kind = kind
        return AsyncThrowingStream { continuation in
            let streamNumber = services.opened(id, kind, continuation)
            let task = Task {
                var random = Noise(state: UInt64(streamNumber))
                var heard = 0
                var utterance: (id: UUID, start: Int, text: [String], quiet: Int)?
                for await chunk in audio {
                    heard += chunk.count
                    let level = (chunk.reduce(Float(0)) { $0 + $1 * $1 } / Float(max(chunk.count, 1))).squareRoot()
                    if level > 0.02 {
                        var current = utterance ?? (UUID(), heard - chunk.count, [], 0)
                        current.quiet = 0
                        if (heard / chunk.count) % 4 == 0 || current.text.isEmpty {
                            current.text.append(words.randomElement(using: &random)!)
                            continuation.yield(token(current.id, current.text, false, current.start, heard, &random))
                        }
                        utterance = current
                    } else if var current = utterance {
                        current.quiet += 1
                        utterance = current
                        if current.quiet >= 6 {
                            if Int.random(in: 0..<8, using: &random) != 0 {
                                if case .enqueued = continuation.yield(token(current.id, current.text, true, current.start, heard, &random)) {
                                    services.generatedFinal()
                                }
                            }
                            utterance = nil
                        }
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in
                task.cancel()
                services.closed(id)
            }
        }
    }

    private func token(_ id: UUID, _ text: [String], _ final: Bool, _ start: Int, _ end: Int, _ random: inout Noise) -> TranscriptToken {
        TranscriptToken(
            utteranceID: id, text: text.joined(separator: " "), isFinal: final,
            timestamp: Date().timeIntervalSince1970, confidence: Float.random(in: 0.35...0.99, using: &random),
            speechStartSample: start, speechEndSample: end
        )
    }
}

struct PitchEmbedder: SpeakerEmbedding {
    func embed(samples: [Float], sampleRate: Double) -> [Float]? {
        guard samples.count > 4_000 else { return nil }
        var crossings = 0
        var loud = 0
        var above = false
        for sample in samples {
            if abs(sample) > 0.02 { loud += 1 }
            if sample > 0.02, !above { crossings += 1; above = true }
            if sample < -0.02 { above = false }
        }
        guard loud > samples.count / 5 else { return nil }
        let pitch = Float(crossings) * Float(sampleRate) / Float(samples.count)
        let wobble = Float(samples.count % 977) / 20_000
        return voicePitches.map { max(0, 1 - abs(pitch - $0) / 60) + wobble }
    }
}

struct SoakSoundDetector: SoundEventDetecting {
    func observations(audio: AsyncStream<[Float]>) -> AsyncStream<SoundObservation> {
        AsyncStream { continuation in
            let task = Task {
                let sounds = ["smoke_detector", "siren", "glass_breaking", "dog_bark", "door_bell"]
                var heard = 0
                var next = 0
                for await chunk in audio {
                    heard += chunk.count
                    if heard >= 45 * sampleRate {
                        heard = 0
                        continuation.yield(SoundObservation(identifier: sounds[next % sounds.count], confidence: 0.95, timestamp: Date().timeIntervalSince1970))
                        next += 1
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

@MainActor
final class SoakNetwork: NetworkMonitoring {
    var current: NetworkConditions? = .wifi
    var onChange: (@MainActor (NetworkConditions) -> Void)?

    func report(connected: Bool) {
        let conditions = NetworkConditions(isConnected: connected)
        current = conditions
        onChange?(conditions)
    }
}
