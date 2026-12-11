import Foundation
import Testing
import OzenKit
import OzenPlatform

private let replayFolder = ProcessInfo.processInfo.environment["OZEN_ALERT_CLIPS"]
private let replayOutput = ProcessInfo.processInfo.environment["OZEN_ALERT_OUT"]

@Suite("The iPhone's smoke alert over recorded clips", .enabled(if: replayFolder != nil && replayOutput != nil))
struct SoundAlertReplayTests {
    private struct Heard: Sendable {
        var name: String
        var alerted = false
        var otherSounds = 0
        var classifierFailed = false
    }

    private final class Failure: @unchecked Sendable {
        private let lock = NSLock()
        private var failed = false
        func note(_ available: Bool) { if !available { lock.withLock { failed = true } } }
        var happened: Bool { lock.withLock { failed } }
    }

    private static func replay(_ file: URL) async throws -> Heard {
        let data = try Data(contentsOf: file)
        let samples: [Float] = data.withUnsafeBytes { raw in
            (0..<data.count / 2).map { Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self))) / 32768 }
        }
        let audio = AsyncStream<[Float]> { continuation in
            for start in stride(from: 0, to: samples.count, by: 1600) {
                continuation.yield(Array(samples[start..<min(start + 1600, samples.count)]))
            }
            continuation.finish()
        }
        let failure = Failure()
        var policy = SoundEventPolicy()
        var heard = Heard(name: file.deletingPathExtension().lastPathComponent)
        for await observation in SoundAnalysisDetector().observations(audio: audio, availability: { failure.note($0) }) {
            if observation.identifier != "smoke_detector" { heard.otherSounds += 1 }
            if let event = policy.evaluate(observation)?.event, event.identifier == "smoke_detector", event.importance == .critical {
                heard.alerted = true
            }
        }
        heard.classifierFailed = failure.happened
        return heard
    }

    @Test("writes what the app's detector and alert policy raise for every clip")
    func replayClips() async throws {
        let folder = URL(fileURLWithPath: try #require(replayFolder))
        let known = try #require(SoundAnalysisDetector.knownIdentifiers(), "the sound classifier can't be created on this machine")
        try #require(known.contains("smoke_detector"), "this classifier has no smoke_detector label")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "pcm" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        try #require(!files.isEmpty)
        var results: [Heard] = []
        try await withThrowingTaskGroup(of: Heard.self) { group in
            var waiting = files.makeIterator()
            for _ in 0..<ProcessInfo.processInfo.activeProcessorCount {
                if let file = waiting.next() { group.addTask { try await Self.replay(file) } }
            }
            while let heard = try await group.next() {
                results.append(heard)
                if results.count % 100 == 0 { print("OZENALERT \(results.count) of \(files.count)") }
                if let file = waiting.next() { group.addTask { try await Self.replay(file) } }
            }
        }
        let broken = results.filter(\.classifierFailed).map(\.name)
        #expect(broken.isEmpty, "the classifier stopped working on \(broken.count) clips")
        let otherSounds = results.reduce(0) { $0 + $1.otherSounds }
        print("OZENALERT classifier readings of other sounds: \(otherSounds)")
        #expect(otherSounds > 0, "the classifier reported nothing but smoke alarms: it is not running")
        let lines = results.sorted { $0.name < $1.name }.map { "\($0.name)\t\($0.alerted ? 1 : 0)" }
        try (["name\talerted"] + lines).joined(separator: "\n").appending("\n")
            .write(toFile: try #require(replayOutput), atomically: true, encoding: .utf8)
    }
}
