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
///
/// During a call the sound detector must go on hearing the room while
/// everything else hears the caller. With a `room` the last output comes
/// from there instead of from `source`; the counts are of `source` alone.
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

        func finish(_ which: Range<Int>) {
            for sink in sinks[which] { sink.finish() }
        }
    }

    private final class Delivery: @unchecked Sendable {
        let lock = NSLock()
        let count: Int
        let limit: Int
        var buffers: Buffers
        var samples = 0
        var finished = false
        var roomFinished = false

        init(count: Int, limit: Int) {
            self.count = count
            self.limit = limit
            buffers = Buffers(count: count, limit: limit)
        }
    }

    private let delivery: Delivery
    private let pump: Task<Void, Never>
    private let roomPump: Task<Void, Never>?
    /// The outputs `source` feeds: all of them, or all but the room's.
    private let fed: Range<Int>
    var hearsRoomApart: Bool { roomPump != nil }
    private var current: Buffers { delivery.lock.withLock { delivery.buffers } }
    public var outputs: [AsyncStream<[Float]>] { current.streams }
    var engineSamples: ArrivalCounter { current.engineSamples }

    /// Chunks handed to the outputs so far, counted before any consumer can
    /// read them: one that counts its own reads knows what still waits.
    var delivered: Int { current.handedOut.value }

    /// Nothing more comes from `source`; what came is in the outputs.
    var sourceEnded: Bool { delivery.lock.withLock { delivery.finished } }

    /// Chunks each output holds for a consumer that isn't reading: two
    /// minutes or more of audio at the chunk sizes microphones deliver,
    /// far more than any live consumer falls behind by.
    public static let defaultBufferLimit = 3_000

    public init(
        source: AsyncStream<[Float]>,
        count: Int,
        room: AsyncStream<[Float]>? = nil,
        bufferLimit: Int = AudioFanOut.defaultBufferLimit,
        onGlitch: @escaping @Sendable () -> Void = {},
        onChunk: @escaping @Sendable ([Float]) -> Void = { _ in }
    ) {
        let delivery = Delivery(count: count, limit: bufferLimit)
        self.delivery = delivery
        let all = max(count, 1)
        let fed = 0..<(room == nil ? all : all - 1)
        self.fed = fed
        roomPump = room.map { room in
            Task {
                for await incoming in room {
                    if Task.isCancelled { break }
                    let buffers = delivery.lock.withLock { delivery.buffers }
                    buffers.sinks[all - 1].yield(Self.withoutGlitches(incoming))
                }
                let last = delivery.lock.withLock {
                    delivery.roomFinished = true
                    return delivery.buffers
                }
                last.finish(fed.upperBound..<all)
            }
        }
        pump = Task {
            for await incoming in source {
                // What was taken of a caller's sound isn't given again, so
                // it still goes on its way: the next session replays it.
                if room == nil, Task.isCancelled { break }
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
                for sink in buffers.sinks[fed].dropFirst() { sink.yield(chunk) }
                if Task.isCancelled { break }
            }
            let last = delivery.lock.withLock {
                delivery.finished = true
                return delivery.buffers
            }
            last.finish(fed)
        }
    }

    /// Only before attaching consumers. Returns the microphone position
    /// since this fan started, including chunks lost to buffer overflow.
    func discardBeforeListening() -> Int {
        let fresh = Buffers(count: delivery.count, limit: delivery.limit)
        let all = 0..<fresh.sinks.count
        let (old, position, finished, roomFinished) = delivery.lock.withLock {
            let old = delivery.buffers
            delivery.buffers = fresh
            return (old, delivery.samples, delivery.finished, delivery.roomFinished)
        }
        old.finish(all)
        if finished { fresh.finish(fed) }
        if roomFinished { fresh.finish(fed.upperBound..<all.upperBound) }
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
        roomPump?.cancel()
    }

    /// Returns once a cancelled one has passed on the last piece it took.
    func passedOn() async { await pump.value }
}
