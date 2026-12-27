import Foundation
import Testing
@testable import OzenKit

@Suite("Telling a voice from household noise before Whisper sees it")
struct VoiceEvidenceTests {
    let chunk = VoiceEvidence.chunkSamples

    final class Recorder: @unchecked Sendable {
        var inputs: [[Float]] = []
        var answers: [Float?]
        init(_ answers: [Float?]) { self.answers = answers }
        func score(_ input: [Float]) -> Float? {
            inputs.append(input)
            return answers.isEmpty ? 0 : answers.removeFirst()
        }
    }

    @Test("the last unscored samples are scored only when asked")
    func unscoredTail() {
        let recorder = Recorder([0, 0.9])
        var evidence = VoiceEvidence(score: recorder.score)
        evidence.append([Float](repeating: 0.2, count: chunk))
        evidence.append([Float](repeating: 0.2, count: 100))
        #expect(evidence.hasVoice(inFirst: chunk + 100) == false)
        #expect(evidence.hasVoice(inFirst: chunk + 100, countUnscoredSound: true) == true)
        #expect(evidence.hasVoice(inFirst: chunk + 100, countUnscoredSound: true) == true)
        #expect(recorder.inputs.count == 2)
        #expect(evidence.hasVoice(inFirst: chunk, countUnscoredSound: true) == false)
    }

    @Test("noise only: no voice")
    func noise() {
        let recorder = Recorder([0.1, 0.2, 0.3])
        var evidence = VoiceEvidence(score: recorder.score)
        evidence.append([Float](repeating: 0.01, count: chunk * 3))
        #expect(evidence.hasVoice(inFirst: chunk * 3) == false)
    }

    @Test("one voiced chunk is enough, even at the edge of the line")
    func oneVoicedChunk() {
        let recorder = Recorder([0.1, 0.1, 0.9])
        var evidence = VoiceEvidence(score: recorder.score)
        evidence.append([Float](repeating: 0.01, count: chunk * 3))
        #expect(evidence.hasVoice(inFirst: chunk * 3) == true)
        #expect(evidence.hasVoice(inFirst: chunk * 2 + 1) == true)
        #expect(evidence.hasVoice(inFirst: chunk * 2) == false)
    }

    @Test("nothing scored yet, or a failed scorer, never removes a line")
    func unknown() {
        var fresh = VoiceEvidence(score: Recorder([0.1]).score)
        fresh.append([Float](repeating: 0.01, count: chunk - 1))
        #expect(fresh.hasVoice(inFirst: chunk - 1) == nil)

        var broken = VoiceEvidence(score: Recorder([0.1, nil]).score)
        broken.append([Float](repeating: 0.01, count: chunk * 3))
        #expect(broken.hasVoice(inFirst: chunk * 3) == nil)
    }

    @Test("one failed score leaves only its own chunk unknown; the gate works again after it")
    func recoversAfterAFailure() {
        var evidence = VoiceEvidence(score: Recorder([nil, 0.1, 0.1]).score)
        evidence.append([Float](repeating: 0.01, count: chunk * 3))
        #expect(evidence.hasVoice(inFirst: chunk * 3) == nil)
        evidence.drop(prefix: chunk)
        #expect(evidence.hasVoice(inFirst: chunk * 2) == false)
    }

    @Test("counts the voiced chunks in a stretch, following the caller's drops")
    func countsVoicedChunks() {
        var evidence = VoiceEvidence(score: Recorder([0.1, 0.9, 0.8, 0.1]).score)
        evidence.append([Float](repeating: 0.01, count: chunk * 4))
        #expect(evidence.voicedChunks(inFirst: chunk * 4) == 2)
        #expect(evidence.voicedChunks(inFirst: chunk * 2) == 1)
        #expect(evidence.voicedChunks(inFirst: chunk) == 0)
        evidence.drop(prefix: chunk * 2)
        #expect(evidence.voicedChunks(inFirst: chunk * 2) == 1)
    }

    @Test("a chunk the scorer couldn't read, or none scored yet, leaves the count unknown")
    func countUnknown() {
        var broken = VoiceEvidence(score: Recorder([0.9, nil]).score)
        broken.append([Float](repeating: 0.01, count: chunk * 2))
        #expect(broken.voicedChunks(inFirst: chunk * 2) == nil)

        var fresh = VoiceEvidence(score: Recorder([]).score)
        fresh.append([Float](repeating: 0.01, count: chunk - 1))
        #expect(fresh.voicedChunks(inFirst: chunk - 1) == nil)
    }

    @Test("follows the caller dropping the start of its buffer")
    func drop() {
        let recorder = Recorder([0.9, 0.1, 0.1])
        var evidence = VoiceEvidence(score: recorder.score)
        evidence.append([Float](repeating: 0.01, count: chunk * 3))
        #expect(evidence.hasVoice(inFirst: chunk) == true)
        evidence.drop(prefix: chunk)
        #expect(evidence.hasVoice(inFirst: chunk * 2) == false)
    }

    @Test("a short line just after a drop is judged on its own audio, not on the pause dropped with the line before")
    func shortLineAfterADropInsideAChunk() {
        let loudShare: VoiceEvidence.Scorer = { input in
            Float(input.dropFirst(VoiceEvidence.contextSamples).filter { $0 > 0.5 }.count) / Float(VoiceEvidence.chunkSamples)
        }
        var evidence = VoiceEvidence(score: loudShare)
        let loud = { (count: Int) in [Float](repeating: 1, count: count) }
        let quiet = { (count: Int) in [Float](repeating: 0, count: count) }
        evidence.append(loud(chunk * 2) + quiet(1808))
        evidence.drop(prefix: chunk * 2 + 1808)
        evidence.append(quiet(1000) + loud(2200) + quiet(4992))
        #expect(evidence.hasVoice(inFirst: chunk * 2) == true)
    }

    @Test("after a drop inside a chunk, the scorer sees only audio from the drop on, with the samples just before it as context")
    func dropInsideAChunk() throws {
        let recorder = Recorder([])
        var evidence = VoiceEvidence(score: recorder.score)
        let samples = (0..<(chunk * 3)).map { Float($0) }
        let cut = chunk + 600
        evidence.append(Array(samples[0..<(chunk + 1000)]))
        evidence.drop(prefix: cut)
        evidence.append(Array(samples[(chunk + 1000)...]))
        try #require(recorder.inputs.count == 2)
        #expect(Array(recorder.inputs[1].suffix(chunk)) == Array(samples[cut..<(cut + chunk)]))
        #expect(Array(recorder.inputs[1].prefix(VoiceEvidence.contextSamples)) == Array(samples[(cut - VoiceEvidence.contextSamples)..<cut]))
    }

    @Test("the scorer sees each chunk after the end of the one before, in arrival pieces of any size")
    func context() throws {
        let recorder = Recorder([])
        var evidence = VoiceEvidence(score: recorder.score)
        let samples = (0..<(chunk * 2)).map { Float($0) }
        evidence.append(Array(samples[0..<1000]))
        evidence.append(Array(samples[1000...]))
        try #require(recorder.inputs.count == 2)
        #expect(recorder.inputs[0].count == VoiceEvidence.contextSamples + chunk)
        #expect(recorder.inputs[0].prefix(VoiceEvidence.contextSamples).allSatisfy { $0 == 0 })
        #expect(Array(recorder.inputs[1].prefix(VoiceEvidence.contextSamples)) == Array(samples[(chunk - VoiceEvidence.contextSamples)..<chunk]))
        #expect(Array(recorder.inputs[1].suffix(chunk)) == Array(samples[chunk...]))
    }

    @Test("a stretch too quiet to hold speech is not scored and counts as no voice")
    func silentStretchIsNotScored() {
        let recorder = Recorder([])
        var evidence = VoiceEvidence(score: recorder.score)
        evidence.append([Float](repeating: 0, count: chunk * 3))
        #expect(recorder.inputs.isEmpty)
        #expect(evidence.hasVoice(inFirst: chunk * 3) == false)
        #expect(evidence.voicedChunks(inFirst: chunk * 3) == 0)
    }

    @Test("a quiet stretch does not stop the next sound from being scored with its own lead-in")
    func soundAfterQuietIsScored() throws {
        let recorder = Recorder([0.9])
        var evidence = VoiceEvidence(score: recorder.score)
        evidence.append([Float](repeating: 0, count: chunk))
        evidence.append([Float](repeating: 0.01, count: chunk))
        try #require(recorder.inputs.count == 1)
        #expect(evidence.hasVoice(inFirst: chunk * 2) == true)
        #expect(recorder.inputs[0].count == VoiceEvidence.contextSamples + chunk)
        #expect(recorder.inputs[0][VoiceEvidence.contextSamples - 1] == 0)
    }

    private func heard(around silences: [Int]) -> Int? {
        final class Memory { var heard = 0 }
        let memory = Memory()
        let intake = SpeechIntake(
            voiceScorer: { _ in
                defer { memory.heard += 1 }
                return memory.heard == 0 ? 0.9 : 0.1
            },
            forgetVoice: { memory.heard = 0 }
        )
        let sound = [Float](repeating: 0.01, count: chunk)
        var length = chunk * 2
        intake.append(sound)
        intake.append(sound)
        for count in silences {
            intake.append([Float](repeating: 0, count: chunk * count))
            intake.append(sound)
            length += chunk * (count + 1)
        }
        return intake.voicedChunks(upTo: length)
    }

    @Test("after a long silence the voice model starts afresh")
    func longSilenceStartsAfresh() {
        #expect(heard(around: [3]) == 2)
        #expect(heard(around: [40]) == 2)
        #expect(heard(around: [3, 3]) == 3)
    }

    @Test("a short silence inside a sentence keeps the voice model's memory, and short ones do not add up")
    func shortSilenceKeepsMemory() {
        #expect(heard(around: [1]) == 1)
        #expect(heard(around: [2]) == 1)
        #expect(heard(around: [2, 2]) == 1)
    }

    @Test("a short quiet burst in an otherwise silent window is still scored")
    func shortBurstIsScored() {
        let recorder = Recorder([0.9])
        var evidence = VoiceEvidence(score: recorder.score)
        var window = [Float](repeating: 0, count: chunk)
        for index in 700..<1388 { window[index] = 0.0012 }
        evidence.append(window)
        #expect(recorder.inputs.count == 1)
        #expect(evidence.hasVoice(inFirst: chunk) == true)
    }
}
