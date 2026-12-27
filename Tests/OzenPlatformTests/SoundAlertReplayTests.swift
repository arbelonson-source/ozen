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
        var smokeConfidence = 0.0
        var smokeLabel = "-"
        var smokeBeat = false
        var monoxideBeat = false
        var monoxideAlerted = false

        var line: String {
            [name, alerted ? "1" : "0", String(smokeConfidence), smokeLabel, smokeBeat ? "1" : "0", monoxideBeat ? "1" : "0", monoxideAlerted ? "1" : "0"]
                .joined(separator: "\t")
        }
    }

    private static let beatConfidence = 0.9

    private static func isSmokeClass(_ identifier: String) -> Bool {
        identifier.contains("smoke") || identifier.contains("fire_alarm")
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
        let chunks = stride(from: 0, to: samples.count, by: 1600).map { Array(samples[$0..<min($0 + 1600, samples.count)]) }
        var heard = Heard(name: file.deletingPathExtension().lastPathComponent)
        let smokeBeat = SmokeAlarmPattern()
        let monoxideBeat = CarbonMonoxideAlarmPattern()
        for chunk in chunks {
            if smokeBeat.add(chunk) { heard.smokeBeat = true }
            if monoxideBeat.add(chunk) { heard.monoxideBeat = true }
        }
        let audio = AsyncStream<[Float]> { continuation in
            for chunk in chunks { continuation.yield(chunk) }
            continuation.finish()
        }
        let failure = Failure()
        var policy = SoundEventPolicy()
        var smokeClass: [SoundObservation] = []
        for await observation in SoundAnalysisDetector().observations(audio: audio, availability: { failure.note($0) }) {
            if SoundEventCatalog.isOtherSoundReading(observation.identifier) { heard.otherSounds += 1 }
            if isSmokeClass(observation.identifier) { smokeClass.append(observation) }
            if let event = policy.evaluate(observation)?.event, event.importance == .critical {
                if event.identifier == "smoke_detector" { heard.alerted = true }
                if event.identifier == "carbon_monoxide_alarm" { heard.monoxideAlerted = true }
            }
        }
        let classifierOnly = smokeClass.filter { !(heard.smokeBeat && $0.confidence == beatConfidence) }
        if let top = classifierOnly.max(by: { $0.confidence < $1.confidence }) {
            heard.smokeConfidence = top.confidence
            heard.smokeLabel = top.identifier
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
        print("OZENALERT carbon monoxide alerts: \(results.filter(\.monoxideAlerted).count), smoke beat fired on \(results.filter(\.smokeBeat).count), classifier scored a smoke label on \(results.filter { $0.smokeConfidence > 0 }.count)")
        let lines = results.sorted { $0.name < $1.name }.map(\.line)
        try (["name\talerted\tsmoke_confidence\tsmoke_label\tsmoke_beat\tco_beat\tco_alerted"] + lines).joined(separator: "\n").appending("\n")
            .write(toFile: try #require(replayOutput), atomically: true, encoding: .utf8)
    }
}
