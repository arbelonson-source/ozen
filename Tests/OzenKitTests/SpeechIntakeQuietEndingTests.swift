import Foundation
import Testing
@testable import OzenKit

@Suite("A line is not ended under a voice the loudness detector cannot hear")
struct SpeechIntakeQuietEndingTests {
    private static let chunk = 1_600
    private static let rate = 16_000.0

    private struct Line: Equatable {
        var end: Double
        var decidedAt: Double
    }

    private enum Sound {
        case loud(Double), soft(Double), silence(Double), hiss(Double)
    }

    private static var hearsSoftVoice: VoiceEvidence.Scorer { { EnergyVoiceDetector.rms($0) > 0.0006 ? Float(0.9) : 0 } }

    private func chunks(_ sounds: [Sound]) -> [[Float]] {
        sounds.flatMap { sound -> [[Float]] in
            let (amplitude, seconds): (Float, Double) = switch sound {
            case .loud(let seconds): (0.2, seconds)
            case .soft(let seconds): (0.0008, seconds)
            case .silence(let seconds): (0, seconds)
            case .hiss(let seconds): (0.0006, seconds)
            }
            let chunk = [Float](repeating: amplitude, count: Self.chunk)
            return Array(repeating: chunk, count: Int((seconds * 10).rounded()))
        }
    }

    private func lines(_ sounds: [Sound], scorer: VoiceEvidence.Scorer? = hearsSoftVoice, passChunks: Int = 1) -> [Line] {
        let pause = 11_200
        let pad = 4_800
        let maxSamples = 28 * 16_000
        let intake = SpeechIntake(detector: .forWhisperLines(), pauseSamples: pause, voiceScorer: scorer)
        let audio = chunks(sounds)
        var fed = 0
        var dropped = 0
        var lines: [Line] = []
        var waiting = false
        for _ in 0..<2_000 {
            let next = min(fed + (waiting ? 1 : passChunks), audio.count)
            waiting = false
            for chunk in audio[fed..<next] { intake.append(chunk) }
            fed = next
            if fed == audio.count { intake.markFinished() }
            let status = intake.status()
            guard let speechEnd = status.lastSpeechEnd else {
                if status.finished { break }
                continue
            }
            let atPause = UtteranceCut.lineEndAtPause(
                pauses: status.pauses, speechEnd: speechEnd, total: status.count,
                pause: pause, pad: pad, maxSamples: maxSamples, mostWaiting: 2, finished: status.finished
            )
            guard atPause != nil || status.finished else { continue }
            if UtteranceCut.asksTheVoice(atPause: atPause, total: status.count, maxSamples: maxSamples),
               intake.holdForQuietVoice(lineEnd: atPause ?? speechEnd, pad: pad, most: 3 * 16_000) {
                waiting = true
                continue
            }
            let line = UtteranceCut.finishedLine(
                total: status.count, speechEnd: atPause ?? speechEnd, pad: pad,
                maxSamples: maxSamples, stillTalkingAtCap: false
            )
            intake.drop(prefix: line.end)
            dropped += line.end
            lines.append(Line(end: Double(dropped) / Self.rate, decidedAt: Double(fed * Self.chunk) / Self.rate))
        }
        return lines
    }

    @Test("soft words after a comma are in the line with the words before it")
    func softTail() {
        let lines = lines([.silence(0.6), .loud(1.5), .soft(1.5), .silence(2)])
        #expect(lines.count == 1)
        #expect(lines.first.map { (3.6...4.2).contains($0.end) } == true, "\(lines)")
    }

    @Test("soft words the stop came right after are in the line")
    func softTailAtTheStop() {
        let lines = lines([.silence(0.6), .loud(1.5), .soft(0.6)])
        #expect(lines.count == 1)
        #expect((lines.first?.end ?? 0) >= 2.55, "\(lines)")
    }

    @Test("loud words after soft ones stay in one line")
    func loudAgain() {
        let lines = lines([.silence(0.6), .loud(1), .soft(1.2), .loud(1), .silence(2)])
        #expect(lines.count == 1)
        #expect(lines.first.map { (3.8...4.3).contains($0.end) } == true, "\(lines)")
    }

    @Test("a voice that is never loud again holds a line three seconds and no longer")
    func atMostThreeSeconds() {
        let lines = lines([.silence(0.6), .loud(1.5), .soft(12)])
        #expect(lines.count == 1)
        #expect(lines.first.map { (5.2...5.5).contains($0.end) } == true, "\(lines)")
        #expect((lines.first?.decidedAt ?? 99) <= 6.5, "\(lines)")
    }

    @Test("a real pause still ends the line when it did")
    func realPause() {
        let sounds: [Sound] = [.silence(0.6), .loud(1.5), .silence(1.2), .loud(1.5), .silence(2)]
        let checked = lines(sounds)
        #expect(checked.count == 2)
        #expect(checked == lines(sounds, scorer: nil))
    }

    @Test("a soft voice after a real pause does not stretch the line")
    func softVoiceAfterAPause() {
        let lines = lines([.silence(0.6), .loud(1.5), .silence(1.2), .soft(1), .silence(1.6)])
        #expect(lines.count == 1)
        #expect((lines.first?.end ?? 99) <= 2.5, "\(lines)")
    }

    @Test("a steady noise with no voice in it does not stretch the line")
    func steadyNoise() {
        let lines = lines([.silence(0.6), .loud(1.5), .soft(12)], scorer: { $0.last ?? 0 > 0.1 ? Float(0.9) : 0 })
        #expect(lines.count == 1)
        #expect((lines.first?.end ?? 99) <= 2.5, "\(lines)")
        #expect((lines.first?.decidedAt ?? 99) <= 3, "\(lines)")
    }

    @Test("soft words stay in a line that ended at a pause, however much silence a slow pass left waiting")
    func longBacklog() {
        let lines = lines([.silence(0.6), .loud(1.5), .soft(1.5), .silence(40)], passChunks: 300)
        #expect(lines.count == 1)
        #expect(lines.first.map { (3.6...4.2).contains($0.end) } == true, "\(lines)")
    }

    @Test("a pause a slow pass left waiting still ends the line after its soft tail")
    func slowPass() {
        let lines = lines([.silence(0.6), .loud(1.5), .soft(0.6), .silence(1.2), .loud(1.5), .silence(2)], passChunks: 30)
        #expect(lines.count == 2)
        #expect(lines.first.map { (2.7...3.3).contains($0.end) } == true, "\(lines)")
    }

    @Test("a real pause inside one buffered pass is not bridged, wherever the voice model's chunks fall", arguments: [0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9, 1.0])
    func realPauseInOnePass(lead: Double) {
        for pause in [0.7, 0.8, 0.9, 1.0] {
            let sounds: [Sound] = [.silence(lead), .loud(1.5), .silence(pause), .loud(1.5), .silence(2)]
            let checked = lines(sounds, passChunks: 30)
            #expect(checked.count == 2, "pause \(pause): \(checked)")
            #expect(checked.map(\.end) == lines(sounds, scorer: nil, passChunks: 30).map(\.end), "pause \(pause)")
        }
    }

    @Test("a real pause after a soft tail is not bridged either", arguments: [0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9, 1.0])
    func softTailThenRealPause(lead: Double) {
        for pause in [0.7, 0.8, 0.9, 1.0] {
            let lines = lines([.silence(lead), .loud(1.5), .soft(0.8), .silence(pause), .loud(1.5), .silence(2)], passChunks: 30)
            #expect(lines.count == 2, "pause \(pause): \(lines)")
            #expect(lines.first.map { (lead + 2.2...lead + 2.9).contains($0.end) } == true, "pause \(pause): \(lines)")
        }
    }

    @Test("a real pause in a room with a faint hiss is not bridged", arguments: [0.3, 0.5, 0.7, 0.9])
    func hissingPause(lead: Double) {
        let hearsAboveTheHiss: VoiceEvidence.Scorer = { EnergyVoiceDetector.rms($0) > 0.0007 ? Float(0.9) : 0 }
        let lines = lines([.hiss(lead), .loud(1.5), .hiss(0.8), .loud(1.5), .hiss(2)], scorer: hearsAboveTheHiss, passChunks: 30)
        #expect(lines.count == 2, "\(lines)")
    }

    @Test("a voice model that fails partway through a soft tail leaves the line at the loudness cut, never at a made-up pause")
    func failedScores() {
        let sounds: [Sound] = [.silence(0.6), .loud(1.5), .soft(2.5), .silence(2)]
        final class Calls: @unchecked Sendable { var count = 0 }
        let calls = Calls()
        let checked = lines(sounds, scorer: { input in
            calls.count += 1
            if (12...14).contains(calls.count) { return nil }
            return EnergyVoiceDetector.rms(input) > 0.0006 ? Float(0.9) : 0
        }, passChunks: 60)
        #expect(checked.map(\.end) == lines(sounds, scorer: nil, passChunks: 60).map(\.end), "\(checked)")
    }

    @Test("waiting for the voice model to read a pause costs a finished line a third of a second at most")
    func waitIsShort() throws {
        let sounds: [Sound] = [.hiss(0.6), .loud(1.5), .hiss(2)]
        let checked = try #require(lines(sounds, scorer: { EnergyVoiceDetector.rms($0) > 0.0007 ? Float(0.9) : 0 }).first)
        let unchecked = try #require(lines(sounds, scorer: nil).first)
        #expect(checked.end == unchecked.end)
        #expect((0...0.35).contains(checked.decidedAt - unchecked.decidedAt), "\(checked) \(unchecked)")
    }

    @Test("soft words after a comma's short silence are still in the line when the room's hiss is louder than they are", arguments: [0.3, 0.4, 0.5])
    func commaInAHiss(comma: Double) {
        let hearsAboveTheHiss: VoiceEvidence.Scorer = { EnergyVoiceDetector.rms($0) > 0.0007 ? Float(0.9) : 0 }
        let lines = lines([.hiss(0.6), .loud(1.5), .soft(0.8), .hiss(comma), .soft(1.5), .hiss(2)], scorer: hearsAboveTheHiss)
        #expect(lines.count == 1)
        #expect((lines.first?.end ?? 0) >= 4.4 + comma, "\(lines)")
    }

    @Test("soft words after a comma's short silence are still in the line", arguments: [0.3, 0.4, 0.5])
    func commaThenSoftTail(comma: Double) {
        let lines = lines([.silence(0.6), .loud(1.5), .silence(comma), .soft(1.5), .silence(2)])
        #expect(lines.count == 1)
        #expect((lines.first?.end ?? 0) >= 3.5 + comma, "\(lines)")
    }
}
