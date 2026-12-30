/// Notices a microphone that stops delivering audio or delivers only
/// exact zeros while the screen still says "listening".
///
/// A quiet room still delivers audio (a tap sends a chunk of near-silence
/// every few dozen milliseconds), so no chunks at all means the capture
/// itself died: a Bluetooth hearing aid reconnecting left the tap bound to
/// a format that no longer exists, or the engine failed to restart after a
/// phone call. Without this, captions simply stop and the reader can't
/// tell a dead microphone from a quiet room.
///
/// Missing chunks are timed by the pipeline's own timer. For chunks
/// that do arrive, count samples instead, so changing the chunk size
/// or timer interval cannot change the length of the silence window.
public struct AudioStallWatchdog: Sendable, Equatable {
    /// How often the pipeline calls `tick`.
    public static let tickSeconds = 0.25
    /// The slower check sounds-only uses all night.
    public static let soundsOnlyTickSeconds = 2.0
    private static let sampleRate = 16_000.0

    public let isEnabled: Bool
    /// Seconds between the calls to `tick` this watchdog counts in.
    public let tickSeconds: Double
    /// Consecutive ticks without a new chunk that count as a stall.
    public let stallTicks: Int
    private var lastChunkCount: Int?
    private var quietTicks = 0
    private let silenceSamples: Int
    private var silentSamples = 0
    var countingSilence: Bool { silentSamples > 0 }

    public init(stallSeconds: Double = 6, silenceSeconds: Double = 8) {
        self.init(stallSeconds: stallSeconds, tickSeconds: Self.tickSeconds, silenceSeconds: silenceSeconds)
    }

    private init(stallSeconds: Double, tickSeconds: Double, silenceSeconds: Double) {
        isEnabled = true
        self.tickSeconds = tickSeconds
        stallTicks = max(1, Int((stallSeconds / tickSeconds).rounded(.up)))
        silenceSamples = max(1, Int(silenceSeconds * Self.sampleRate))
    }

    private init(disabled: Void) {
        isEnabled = false
        tickSeconds = Self.tickSeconds
        stallTicks = .max
        silenceSamples = .max
    }

    public static let disabled = AudioStallWatchdog(disabled: ())

    public var stallSeconds: Double { Double(stallTicks) * tickSeconds }

    public var silenceSeconds: Double {
        silenceSamples == .max ? .greatestFiniteMagnitude : Double(silenceSamples) / Self.sampleRate
    }

    /// The same stall limit in seconds, counted in ticks of another length.
    /// The limit never shrinks, and grows by less than one tick.
    public func checking(everySeconds seconds: Double) -> AudioStallWatchdog {
        guard isEnabled else { return self }
        return AudioStallWatchdog(stallSeconds: stallSeconds, tickSeconds: seconds, silenceSeconds: silenceSeconds)
    }

    /// A quiet room still has a noise floor. Only whole chunks of exact
    /// zeros count, and an interruption starts the count over.
    public mutating func heard(_ chunk: [Float], systemInterrupted: Bool) {
        guard isEnabled else { return }
        if systemInterrupted || chunk.contains(where: { $0 != 0 }) {
            silentSamples = 0
            return
        }
        silentSamples += chunk.count
    }

    /// Exact zeros, and nothing else, for the whole silence limit.
    public var isSilent: Bool { isEnabled && silentSamples >= silenceSamples }

    /// Call once per timer tick with the running count of chunks received.
    /// Returns `true` exactly once per stall, on the tick that completes it.
    /// While the system holds the audio session (a phone call) nothing is
    /// expected to arrive, so the count starts over.
    public mutating func tick(chunksReceived: Int, systemInterrupted: Bool, elapsedTicks: Int = 1) -> Bool {
        guard isEnabled else { return false }
        if systemInterrupted { silentSamples = 0 }
        if systemInterrupted || chunksReceived != lastChunkCount {
            lastChunkCount = chunksReceived
            quietTicks = 0
            return false
        }
        let before = quietTicks
        quietTicks += max(0, elapsedTicks)
        return before < stallTicks && quietTicks >= stallTicks
    }

    public func ticks(forElapsed seconds: Double) -> Int {
        guard seconds > 0 else { return 0 }
        return Int((seconds / tickSeconds + 1e-9).rounded(.down))
    }

    mutating func resetSilence() {
        silentSamples = 0
    }

    /// A new capture begins; nothing that happened before counts.
    public mutating func reset() {
        lastChunkCount = nil
        quietTicks = 0
        silentSamples = 0
    }
}
