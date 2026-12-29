import Foundation

/// Splits one audio stream into several independent consumers — the
/// transcription engine, the speaker embedder, and later the sound-event
/// classifier all need every sample — without any of them blocking or
/// starving the others. Each output gets its own buffer, so a consumer
/// that's briefly slow (Whisper mid-inference) just falls a little behind
/// rather than dropping audio; consumers are expected to catch up (the
/// engines are written to accumulate quickly and infer separately).
///
/// The buffers are large but not endless. A consumer that stops reading
/// for good while captions run (the sound classifier's request failing
/// mid-conversation, say) would otherwise pile up every sample for the
/// rest of the evening: about 230 MB an hour. Past the limit an output
/// keeps the newest audio and lets the oldest go.
///
/// A glitched buffer (a Bluetooth microphone reconnecting, a converter
/// hiccup) can carry NaN or infinite samples, which spoil everything they
/// touch: a Whisper window turns to nonsense, a voice print never matches.
/// They reach the consumers as silence, and `onGlitch` hears of each such
/// chunk. `onChunk` hears of every chunk the moment it arrives, glitches
/// already turned to silence, before any consumer has touched it.
public struct AudioFanOut: Sendable {
    private final class Buffers: Sendable {
        let streams: [AsyncStream<[Float]>]
        let sinks: [AsyncStream<[Float]>.Continuation]
        let handedOut = ArrivalCounter()
        let engineSamples = ArrivalCounter()

        init(count: Int, limit: Int) {
            let pairs = (0..<max(count, 1)).map { _ in
                AsyncStream<[Float]>.makeStream(bufferingPolicy: .bufferingNewest(max(limit, 1)))
            }
            streams = pairs.map { $0.stream }
            sinks = pairs.map { $0.continuation }
        }

        func finish() {
            for sink in sinks { sink.finish() }
        }
    }

    private final class Delivery: @unchecked Sendable {
        let lock = NSLock()
        let count: Int
        let limit: Int
        var buffers: Buffers
        var samples = 0
        var finished = false

        init(count: Int, limit: Int) {
            self.count = count
            self.limit = limit
            buffers = Buffers(count: count, limit: limit)
        }
    }

    private let delivery: Delivery
    private let pump: Task<Void, Never>
    private var current: Buffers { delivery.lock.withLock { delivery.buffers } }
    public var outputs: [AsyncStream<[Float]>] { current.streams }
    var engineSamples: ArrivalCounter { current.engineSamples }

    /// Chunks handed to the outputs so far, counted before any consumer can
    /// read them: one that counts its own reads knows what still waits.
    var delivered: Int { current.handedOut.value }

    /// Chunks each output holds for a consumer that isn't reading: two
    /// minutes or more of audio at the chunk sizes microphones deliver,
    /// far more than any live consumer falls behind by.
    public static let defaultBufferLimit = 3_000

    public init(
        source: AsyncStream<[Float]>,
        count: Int,
        bufferLimit: Int = AudioFanOut.defaultBufferLimit,
        onGlitch: @escaping @Sendable () -> Void = {},
        onChunk: @escaping @Sendable ([Float]) -> Void = { _ in }
    ) {
        delivery = Delivery(count: count, limit: bufferLimit)
        pump = Task { [delivery] in
            for await incoming in source {
                if Task.isCancelled { break }
                // Claim one side of Clear for the entire chunk. Callbacks
                // and consumers never run under the lock.
                let buffers = delivery.lock.withLock {
                    delivery.samples += incoming.count
                    return delivery.buffers
                }
                let glitched = !incoming.allSatisfy(\.isFinite)
                let chunk = glitched ? Self.withoutGlitches(incoming) : incoming
                if glitched { onGlitch() }
                onChunk(chunk)
                buffers.engineSamples.increment(by: chunk.count)
                buffers.handedOut.increment()
                if case .dropped(let lost) = buffers.sinks[0].yield(chunk) {
                    buffers.engineSamples.increment(by: -lost.count)
                }
                for sink in buffers.sinks.dropFirst() { sink.yield(chunk) }
            }
            let last = delivery.lock.withLock {
                delivery.finished = true
                return delivery.buffers
            }
            last.finish()
        }
    }

    /// Only before attaching consumers. Returns the microphone position
    /// since this fan started, including chunks lost to buffer overflow.
    func discardBeforeListening() -> Int {
        let fresh = Buffers(count: delivery.count, limit: delivery.limit)
        let (old, position, finished) = delivery.lock.withLock {
            let old = delivery.buffers
            delivery.buffers = fresh
            return (old, delivery.samples, delivery.finished)
        }
        old.finish()
        if finished { fresh.finish() }
        return position
    }

    static func withoutGlitches(_ chunk: [Float]) -> [Float] {
        guard !chunk.allSatisfy(\.isFinite) else { return chunk }
        return chunk.map { $0.isFinite ? $0 : 0 }
    }

    /// Stops forwarding and finishes every output. The source stream is
    /// left to its owner (the audio capturer) to end.
    public func cancel() {
        pump.cancel()
    }
}
