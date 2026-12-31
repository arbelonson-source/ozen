#if DEBUG
import AVFoundation
import Foundation
import OzenKit

/// The room's sound from an address on this computer, for a simulator on a
/// Mac without a microphone: `-uiTestMicrophone http://127.0.0.1:…`, 16 kHz
/// mono 16-bit without a header, as `scripts/real-call/home.py` sends it.
///
/// It takes the place of `AVAudioInputManager` alone. Everything above, the
/// call's switch, the captions and their engine, is the app's own. What this
/// leaves out: the audio session, its interruptions and microphone changes.
@MainActor
final class StreamedMicrophone: AudioCapturing {
    private let source: URL
    private let saysWhen: Bool
    private let late: Double
    private let input = AudioInputDescriptor(uid: "streamed", portName: "Streamed", portType: .builtInMic)
    private var reading: Task<Void, Never>?
    private var stillHere: AVAudioEngine?

    private(set) var inputLevel: Float = 0
    var availableInputs: [AudioInputDescriptor] { [input] }
    var selectedInputUID: String? { input.uid }
    var inputInUse: String? { reading == nil ? nil : input.uid }
    var onInputsChanged: (@MainActor () -> Void)?
    var onCaptureLost: (@MainActor () -> Void)?

    static func asked(_ arguments: [String] = ProcessInfo.processInfo.arguments) -> StreamedMicrophone? {
        guard let flag = arguments.firstIndex(of: "-uiTestMicrophone"), flag + 1 < arguments.count,
              let source = URL(string: arguments[flag + 1]), source.host == "127.0.0.1" else { return nil }
        let late = arguments.firstIndex(of: "-uiTestMicrophoneDelay").flatMap { $0 + 1 < arguments.count ? Double(arguments[$0 + 1]) : nil }
        return StreamedMicrophone(source: source, saysWhen: !arguments.contains("-uiTestMicrophoneWithoutTimes"), late: late ?? 0)
    }

    /// `late`: every sound reaches the app that many seconds after it was made,
    /// as with some wireless microphones.
    init(source: URL, saysWhen: Bool, late: Double = 0) {
        self.late = late
        self.source = source
        self.saysWhen = saysWhen
    }

    var isAllowed: Bool { AVAudioApplication.shared.recordPermission == .granted }

    /// The real question, so a person's answer to it is part of the test.
    func requestPermission() async -> AudioPermission {
        await AVAudioApplication.requestRecordPermission() ? .granted : .denied
    }

    func prepareSession(preferredInputUID: String?) async throws {}
    func selectInput(uid: String) throws {}
    func refreshInputs() {}

    func startCapture() throws -> AsyncStream<[Float]> {
        let (stream, sink) = AsyncStream<[Float]>.makeStream()
        try start(yield: { samples, _ in sink.yield(samples) }, finish: { sink.finish() })
        return stream
    }

    /// A call sends out only what was surely recorded while the caller may
    /// hear it, so every piece says when it began: its length before it came.
    /// Not every microphone does, hence `-uiTestMicrophoneWithoutTimes`: the
    /// app then works it out, as it does for a real one.
    func startTimedCapture() throws -> AsyncStream<RecordedChunk> {
        let (stream, sink) = AsyncStream<RecordedChunk>.makeStream()
        let clock = RoomClock()
        try start(yield: { [saysWhen] samples, began in
            sink.yield(RecordedChunk(samples: samples, began: clock.began(samples.count, told: saysWhen ? began : nil)))
        }, finish: { sink.finish() })
        return stream
    }

    private func start(yield: @escaping @Sendable ([Float], TimeInterval) -> Void, finish: @escaping @Sendable () -> Void) throws {
        guard isAllowed else { throw CocoaError(.featureUnsupported) }
        stopCapture()
        reading = Task.detached { [source, late, weak self] in
            await Self.read(source, late: late, into: yield)
            finish()
            if !Task.isCancelled { await self?.lost() }
        }
        stayAwake()
    }

    func stopCapture() {
        reading?.cancel()
        reading = nil
        stillHere?.stop()
        stillHere = nil
    }

    private func lost() { onCaptureLost?() }

    /// A phone that records goes on in the background. Playing silence keeps
    /// the simulator's app running in the same way. The simulator has no
    /// earpiece: in a call the loudspeaker is always on.
    private func stayAwake() {
        try? AVAudioSession.sharedInstance().setCategory(.playAndRecord, options: .mixWithOthers)
        try? AVAudioSession.sharedInstance().setActive(true)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1) else { return }
        let engine = AVAudioEngine()
        let silence = AVAudioSourceNode(format: format) { @Sendable isSilence, _, _, _ in
            isSilence.pointee = true
            return noErr
        }
        engine.attach(silence)
        engine.connect(silence, to: engine.mainMixerNode, format: format)
        try? engine.start()
        stillHere = engine
    }

    /// 20 ms at a time, about what a tap on a real microphone gives.
    private nonisolated static func read(_ source: URL, late: Double, into yield: @Sendable ([Float], TimeInterval) -> Void) async {
        guard let (bytes, _) = try? await URLSession.shared.bytes(from: source) else { return }
        var onTheirWay: [[Float]] = []
        var chunk: [Float] = []
        chunk.reserveCapacity(320)
        var low: UInt8?
        do {
            for try await byte in bytes {
                guard let first = low else { low = byte; continue }
                chunk.append(Float(Int16(bitPattern: UInt16(first) | UInt16(byte) << 8)) / 32_768)
                low = nil
                if chunk.count == 320 {
                    onTheirWay.append(chunk)
                    if Double(onTheirWay.count) * 0.02 > late {
                        yield(onTheirWay.removeFirst(), ProcessInfo.processInfo.systemUptime - 0.02 - late)
                    }
                    chunk.removeAll(keepingCapacity: true)
                }
            }
        } catch {}
    }
}
#endif
