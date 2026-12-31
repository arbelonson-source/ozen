import Foundation
import AVFoundation
import SoundAnalysis
import OzenKit

/// Apple's built-in sound classifier (SoundAnalysis, on-device, ~300
/// labels) fed from the same 16 kHz stream the transcription engines get.
/// Produces raw `SoundObservation`s; `SoundEventPolicy` in OzenKit decides
/// which become alerts, so the only job here is to run the classifier and
/// forward what it says.
///
/// Apple publishes no static list of the classifier's labels, so the
/// catalog in OzenKit was assembled from runtime dumps; `knownIdentifiers`
/// lets Settings show which of those this device's classifier actually
/// has, instead of promising a "doorbell" alert that can never fire.
public struct SoundAnalysisDetector: SoundEventDetecting {
    /// Readings below this never leave the detector; the policy applies
    /// its own, higher floor on top.
    private let forwardingConfidence: Double
    private let windowSeconds: Double

    public init(forwardingConfidence: Double = 0.3, windowSeconds: Double = 1.5) {
        self.forwardingConfidence = forwardingConfidence
        self.windowSeconds = windowSeconds
    }

    /// The labels this device's classifier reports, or nil if the
    /// classifier can't be created at all (very old OS, missing model).
    public static func knownIdentifiers() -> Set<String>? {
        guard let request = try? SNClassifySoundRequest(classifierIdentifier: .version1) else { return nil }
        return Set(request.knownClassifications)
    }

    /// How many times a failed classifier is set up again in any ten
    /// minutes. Past that it's left alone until the oldest attempt is ten
    /// minutes old, then tried again (see `RestartBudget`). The attempts
    /// are spaced out: asked with every chunk of audio, about 23 a second,
    /// all five went in a fifth of a second and a two-second rough patch
    /// left the smoke alarm unheard for ten minutes.
    static let maximumRestarts = 5
    static let restartWindowSeconds: TimeInterval = 600
    static let restartSpacingSeconds: TimeInterval = 15
    static let smokeDetector = "smoke_detector"
    static let carbonMonoxideAlarm = "carbon_monoxide_alarm"
    static let smokeAlarmBeatConfidence = 0.9

    public func observations(audio: AsyncStream<[Float]>) -> AsyncStream<SoundObservation> {
        observations(audio: audio, availability: { _ in })
    }

    public func observations(audio: AsyncStream<[Float]>, availability: @escaping @Sendable (Bool) -> Void) -> AsyncStream<SoundObservation> {
        readings(audio: audio, availability: availability).individualObservations()
    }

    public func readings(audio: AsyncStream<[Float]>, availability: @escaping @Sendable (Bool) -> Void) -> AsyncStream<[SoundObservation]> {
        let forwardingConfidence = forwardingConfidence
        let windowSeconds = windowSeconds
        return AsyncStream { continuation in
            let task = Task.detached(priority: .utility) {
                guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false) else {
                    continuation.finish()
                    return
                }
                // The analyzer's request can fail partway through a
                // conversation; a new analyzer picks up from the next chunk,
                // so a doorbell later in the evening still gets through.
                var session = Self.makeSession(format: format, continuation: continuation, forwardingConfidence: forwardingConfidence, windowSeconds: windowSeconds)
                var supervisor = SoundClassifierSupervisor(budget: RestartBudget(limit: Self.maximumRestarts, windowSeconds: Self.restartWindowSeconds, minimumSpacingSeconds: Self.restartSpacingSeconds), firstLoadIsFree: false)
                var framePosition: AVAudioFramePosition = 0
                let smokeAlarmBeat = SmokeAlarmPattern()
                let carbonMonoxideBeat = CarbonMonoxideAlarmPattern()
                for await chunk in audio {
                    if Task.isCancelled { break }
                    // The beat of a smoke alarm's three-beep signal, heard
                    // even when the classifier scores the alarm low under
                    // other noise. It yields the same smoke detector label as
                    // the classifier; the policy's shared cooldown keeps one
                    // alert when both hear it. An empty chunk resets it.
                    if smokeAlarmBeat.add(chunk) {
                        continuation.yield([SoundObservation(identifier: Self.smokeDetector, confidence: Self.smokeAlarmBeatConfidence, timestamp: Date().timeIntervalSince1970)])
                    }
                    // The four short beeps of a carbon monoxide alarm, heard
                    // the same way, as its own critical sound. An empty chunk
                    // resets it too.
                    if carbonMonoxideBeat.add(chunk) {
                        continuation.yield([SoundObservation(identifier: Self.carbonMonoxideAlarm, confidence: Self.smokeAlarmBeatConfidence, timestamp: Date().timeIntervalSince1970)])
                    }
                    // A gap: sound alerts were off. A new analyzer forgets
                    // the audio the old one held, so none of it is
                    // classified, on its own or joined to what comes next.
                    if chunk.isEmpty {
                        supervisor.audioGap()
                        session?.analyzer.removeAllRequests()
                        session = Self.makeSession(format: format, continuation: continuation, forwardingConfidence: forwardingConfidence, windowSeconds: windowSeconds)
                        framePosition = 0
                        continue
                    }
                    let working = session != nil && session?.observer.hasFailed != true
                    let uptime = ProcessInfo.processInfo.systemUptime
                    switch supervisor.step(hasWorkingClassifier: working, at: uptime) {
                    case .skip:
                        if let change = supervisor.takeChange() { availability(change) }
                        continue
                    case .restart:
                        session = Self.makeSession(format: format, continuation: continuation, forwardingConfidence: forwardingConfidence, windowSeconds: windowSeconds)
                        framePosition = 0
                        if session == nil { supervisor.restartGaveNoClassifier() }
                    case .classify:
                        break
                    }
                    if let change = supervisor.takeChange() { availability(change) }
                    guard let current = session, let buffer = Self.pcmBuffer(from: chunk, format: format) else { continue }
                    // Synchronous and CPU-bound: this is exactly why the
                    // whole loop runs on a detached utility-priority task
                    // rather than anywhere near the main actor.
                    current.analyzer.analyze(buffer, atAudioFramePosition: framePosition)
                    framePosition += AVAudioFramePosition(chunk.count)
                }
                Self.finish(session, availability: availability)
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    struct Session {
        let analyzer: SNAudioStreamAnalyzer
        let observer: ClassificationObserver
    }

    static func finish(_ session: Session?, availability: @Sendable (Bool) -> Void) {
        guard let session else { return }
        session.analyzer.completeAnalysis()
        if session.observer.hasFailed { availability(false) }
    }

    private static func makeSession(
        format: AVAudioFormat,
        continuation: AsyncStream<[SoundObservation]>.Continuation,
        forwardingConfidence: Double,
        windowSeconds: Double
    ) -> Session? {
        let analyzer = SNAudioStreamAnalyzer(format: format)
        let observer = ClassificationObserver(continuation: continuation, minimumConfidence: forwardingConfidence)
        do {
            let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
            let window = CMTime(seconds: windowSeconds, preferredTimescale: 16_000)
            if case .durationRange(let range) = request.windowDurationConstraint, range.containsTime(window) {
                request.windowDuration = window
            }
            request.overlapFactor = 0.5
            try analyzer.add(request, withObserver: observer)
        } catch {
            return nil
        }
        return Session(analyzer: analyzer, observer: observer)
    }

    private static func pcmBuffer(from samples: [Float], format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard !samples.isEmpty,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channelData = buffer.floatChannelData
        else {
            return nil
        }
        buffer.frameLength = buffer.frameCapacity
        samples.withUnsafeBufferPointer { pointer in
            guard let base = pointer.baseAddress else { return }
            channelData[0].update(from: base, count: samples.count)
        }
        return buffer
    }
}

/// Receives classifier results on the analyzer's own queue and forwards
/// the top few confident labels of each window. A failure is only noted:
/// the detector's loop sets up a new analyzer rather than ending the
/// stream of observations.
final class ClassificationObserver: NSObject, SNResultsObserving, @unchecked Sendable {
    private let continuation: AsyncStream<[SoundObservation]>.Continuation
    private let minimumConfidence: Double
    private let lock = NSLock()
    private var failed = false

    var hasFailed: Bool {
        lock.withLock { failed }
    }

    init(continuation: AsyncStream<[SoundObservation]>.Continuation, minimumConfidence: Double) {
        self.continuation = continuation
        self.minimumConfidence = minimumConfidence
    }

    func request(_ request: SNRequest, didProduce result: SNResult) {
        guard let classification = result as? SNClassificationResult else { return }
        let timestamp = Date().timeIntervalSince1970
        // Not `.prefix(3)`: with ~300 possible labels, speech, music or
        // chatter can occupy the top ranks whenever family is talking or the
        // TV is on, pushing a doorbell or kettle further down and dropping
        // it before it ever reaches `SoundEventPolicy`. Filtering by catalog
        // membership instead keeps every sound this app tracks.
        forward(classification.classifications.map { (identifier: $0.identifier, confidence: $0.confidence) }, timestamp: timestamp)
    }

    func forward(_ candidates: [(identifier: String, confidence: Double)], timestamp: TimeInterval) {
        let reading = SoundEventCatalog.matchingObservations(from: candidates, minimumConfidence: minimumConfidence, timestamp: timestamp)
        guard !reading.isEmpty else { return }
        let rival = candidates.lazy.filter { SoundEventCatalog.smokeAlarmRivals.contains($0.identifier) }.map { $0.confidence }.max()
        continuation.yield(reading.map { observation in
            guard observation.identifier == SoundAnalysisDetector.smokeDetector, let rival else { return observation }
            return SoundObservation(identifier: observation.identifier, confidence: observation.confidence,
                                    timestamp: observation.timestamp, rivalConfidence: rival)
        })
    }

    func request(_ request: SNRequest, didFailWithError error: Error) {
        lock.withLock { failed = true }
    }

    func requestDidComplete(_ request: SNRequest) {
        // Only after `completeAnalysis`, when the audio has ended; the
        // detector's loop finishes the stream itself.
    }
}
