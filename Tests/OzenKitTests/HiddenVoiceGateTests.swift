import Foundation
import Testing
@testable import OzenKit

@Suite("Publishing captions with a hidden reader")
struct HiddenVoiceGateTests {
    private let reader = SpeakerProfile(name: "Reader", embedding: [1, 0], hidden: true)
    private let guest: [Float] = [0, 1]
    private let first = UUID()
    private let next = UUID()

    @Test("Showing one of two readers only releases that person's later speech")
    func twoReadersDuringLoad() {
        var gate = HiddenVoiceGate()
        let second = SpeakerProfile(name: "Second", embedding: guest, hidden: true)
        var visible = reader
        visible.hidden = false
        gate.configure([visible, second], hiddenUntil: [visible.id: 48_000])
        let after = UUID()
        for offset in [0, 24_000] {
            gate.observe(reader.embedding, for: first, at: offset)
            gate.observe(reader.embedding, for: next, at: 48_000 + offset)
            gate.observe(second.embedding, for: after, at: 96_000 + offset)
        }
        #expect(gate.decision(for: first, ended: true, waited: 4) == .hide)
        #expect(gate.decision(for: next, ended: true, waited: 4) == .show)
        #expect(gate.decision(for: after, ended: true, waited: 4) == .hide)
        gate.configure([visible])
        #expect(!gate.isEnabled)
    }

    @Test("Only a usable hidden print for the running recognizer can hold captions")
    func incompatibleProfilesDoNotDelayWords() {
        var gate = HiddenVoiceGate()
        let invalid: [[Float]] = [[], [0, 0], [.nan, 0], [.infinity, 0], [.greatestFiniteMagnitude, 0]]
        for print in invalid {
            gate.configure([SpeakerProfile(name: "Invalid", embedding: print, hidden: true)])
            #expect(!gate.isEnabled)
        }
        let saved = [reader, SpeakerProfile(name: "Visitor", embedding: [0, 0, 1])]
        gate.configure(saved, embeddingLength: 3)
        #expect(!gate.isEnabled)
        #expect(gate.decision(for: first, ended: false, waited: 0) == .show)
        gate.configure(saved, embeddingLength: 2)
        #expect(gate.isEnabled)
        gate.observe(reader.embedding, for: first)
        gate.configure(saved, embeddingLength: 3)
        #expect(!gate.isEnabled)
        #expect(!gate.hasReaderEvidence(first))
        gate.configure([reader, SpeakerProfile(name: reader.name, embedding: [0, 0, 1])], embeddingLength: 2)
        #expect(!gate.isEnabled)
    }

    @Test("The recognizer can require stronger evidence, never weaker than the shared threshold")
    func recognizerThreshold() {
        var gate = HiddenVoiceGate()
        gate.configure([reader], minimumSimilarity: 0.75)
        for _ in 0..<2 { gate.observe([0.6, 0.8], for: first) }
        #expect(!gate.hasReaderEvidence(first))
        #expect(gate.decision(for: first, ended: true, waited: 2) == .unsure)
        for _ in 0..<2 { gate.observe([0.8, 0.6], for: next) }
        #expect(gate.decision(for: next, ended: true, waited: 2) == .hide)
        gate.configure([reader], minimumSimilarity: 0.2)
        #expect(!gate.hasReaderEvidence(next))
        for _ in 0..<2 { gate.observe([0.4, 0.9165], for: next) }
        #expect(!gate.hasReaderEvidence(next))
        for _ in 0..<2 { gate.observe([0.6, 0.8], for: first) }
        #expect(gate.decision(for: first, ended: true, waited: 2) == .hide)
    }

    @Test("A clear reader window supports a repeat check but cannot hide ordinary words alone")
    func readerEvidenceForRepeats() {
        var gate = HiddenVoiceGate()
        gate.configure([reader])
        #expect(!gate.hasReaderEvidence(first))
        gate.observe(reader.embedding, for: first)
        #expect(gate.hasReaderEvidence(first))
        #expect(gate.decision(for: first, ended: true, waited: 1) == .unsure)
        gate.observe([0.4, 0.9165], for: first)
        #expect(gate.hasReaderEvidence(first))
        gate.observe(guest, for: first)
        #expect(!gate.hasReaderEvidence(first))
        gate.observe([0.4, 0.9165], for: next)
        gate.observe(reader.embedding, for: next)
        #expect(gate.hasReaderEvidence(next))
        #expect(gate.decision(for: next, ended: true, waited: 2) == .unsure)
        gate.forget(next)
        #expect(!gate.hasReaderEvidence(next))
    }

    @Test("Only a clear guest competes with a reader, and a close score is uncertain")
    func anonymousCompetition() {
        var gate = HiddenVoiceGate()
        gate.configure([reader])
        #expect(gate.isGuest(guest))
        #expect(!gate.isGuest(reader.embedding))
        #expect(!gate.isGuest([0.4, 0.9165]))
        #expect(!gate.isGuest([0, 0]))
        #expect(!gate.isGuest([1]))
        gate.observe([0.8, 0.6], for: first, unnamedScore: 0.9)
        #expect(gate.decision(for: first, ended: true, waited: 1) == .show)
        gate.observe([0.8, 0.6], for: next, unnamedScore: 0.7)
        #expect(!gate.hasReaderEvidence(next))
        #expect(gate.decision(for: next, ended: true, waited: 1) == .unsure)
    }

    @Test("Ordinary captions publish immediately, including a merged name with a visible print")
    func offByDefault() {
        var gate = HiddenVoiceGate()
        #expect(!gate.isEnabled)
        #expect(gate.decision(for: first, ended: false, waited: 0) == .show)
        gate.configure([reader, SpeakerProfile(name: reader.name, embedding: guest)])
        #expect(!gate.isEnabled)
        gate.observe(reader.embedding, for: first)
        #expect(gate.decision(for: first, ended: false, waited: 0) == .show)
    }

    @Test("No partial flashes while two hidden windows arrive, even with an unrelated guest in between")
    func independentLines() {
        var gate = HiddenVoiceGate()
        gate.configure([reader])
        #expect(gate.isEnabled)
        #expect(gate.decision(for: first, ended: false, waited: 0) == .wait)
        gate.observe(reader.embedding, for: first)
        gate.observe(guest, for: next)
        #expect(gate.decision(for: first, ended: false, waited: 1) == .wait)
        #expect(gate.decision(for: next, ended: false, waited: 1) == .wait)
        gate.observe(reader.embedding, for: first)
        #expect(gate.decision(for: first, ended: false, waited: 2) == .hide)
        #expect(gate.decision(for: next, ended: true, waited: 2) == .show)
        #expect(gate.decision(for: first, ended: true, waited: 9) == .hide)
    }

    @Test("A late guest protects mixed speech and a late ambiguous window needs the repeat check")
    func laterEvidence() {
        var gate = HiddenVoiceGate()
        gate.configure([reader])
        for _ in 0..<2 { gate.observe(reader.embedding, for: first) }
        gate.observe([0.4, 0.9165], for: first)
        gate.observe(reader.embedding, for: first)
        #expect(gate.decision(for: first, ended: false, waited: 3) == .wait)
        #expect(gate.decision(for: first, ended: true, waited: 3) == .unsure)
        gate.observe(guest, for: first)
        for _ in 0..<2 { gate.observe(reader.embedding, for: first) }
        #expect(gate.decision(for: first, ended: false, waited: HiddenVoice.longestWait) == .show)
    }

    @Test("Missing and malformed observations never count as a guest or complete a hidden match")
    func uncertainAtDeadline() {
        var gate = HiddenVoiceGate()
        gate.configure([reader])
        let invalid: [[Float]] = [[], [0, 0], [1], [.nan, 1], [0, .infinity], [.greatestFiniteMagnitude, 1]]
        for sample in invalid {
            gate.observe(sample, for: first)
        }
        #expect(gate.decision(for: first, ended: false, waited: 3.99) == .wait)
        #expect(gate.decision(for: first, ended: false, waited: HiddenVoice.longestWait) == .unsure)
        gate.observe(reader.embedding, for: first)
        #expect(gate.decision(for: first, ended: true, waited: 1) == .unsure)
        #expect(gate.decision(for: next, ended: true, waited: 0.1) == .unsure)
    }

    @Test("A mismatched saved print cannot turn a hidden name into a guest or hide a merged visible name")
    func mixedProfileSizes() {
        var gate = HiddenVoiceGate()
        let visible = SpeakerProfile(name: reader.name, embedding: [0, 0, 1])
        gate.configure([reader, visible, SpeakerProfile(name: "Other", embedding: guest, hidden: true)])
        for _ in 0..<2 { gate.observe(reader.embedding, for: first) }
        gate.observe(visible.embedding, for: next)
        #expect(gate.decision(for: first, ended: true, waited: 1) == .show)
        #expect(gate.decision(for: next, ended: true, waited: 1) == .unsure)
    }

    @Test("Reset, forgetting a line and changing speakers clear only the intended evidence")
    func boundaries() {
        var gate = HiddenVoiceGate()
        gate.configure([reader])
        gate.observe(guest, for: first)
        gate.observe(reader.embedding, for: next)
        gate.forget(first)
        gate.configure([reader])
        gate.observe(reader.embedding, for: next)
        #expect(gate.decision(for: first, ended: false, waited: 1) == .wait)
        #expect(gate.decision(for: next, ended: true, waited: 2) == .hide)
        gate.reset()
        #expect(gate.isEnabled)
        #expect(gate.decision(for: next, ended: false, waited: 1) == .wait)
        gate.observe(guest, for: next)
        gate.configure([SpeakerProfile(name: "Another", embedding: guest, hidden: true)])
        #expect(gate.decision(for: next, ended: true, waited: 1) == .unsure)
        gate.configure([])
        #expect(gate.decision(for: next, ended: false, waited: 0) == .show)
    }

    @Test("A finished CAM++ line can resolve a weak reader window between two strong ones")
    func finishedReaderWithWeakWindow() {
        func voice(_ x: Float, _ y: Float, _ axis: Int) -> [Float] {
            var vector = [Float](repeating: 0, count: 512)
            vector[0] = x
            vector[1] = y
            vector[axis] = (1 - x * x - y * y).squareRoot()
            return vector
        }

        let start = voice(0.68, 0.50, 2)
        let weak = voice(0.345, 0.45, 3)
        let end = voice(0.68, 0.50, 5)
        let last = voice(0.386, 0.48, 4)
        let unrelated = voice(0, 0, 6)
        let line = [start, weak, end, last]

        func decision(
            _ windows: [[Float]], ended: Bool = true, waited: Double = 3, rival: (index: Int, score: Float)? = nil,
            length: Int = 512, additionalProfiles: [SpeakerProfile] = []
        ) -> HiddenVoice.Line {
            var gate = HiddenVoiceGate()
            let saved = SpeakerProfile(name: "Reader", embedding: [1] + [Float](repeating: 0, count: length - 1), hidden: true)
            gate.configure([saved] + additionalProfiles, embeddingLength: length)
            for (index, window) in windows.enumerated() {
                gate.observe(Array(window.prefix(length)), for: first, unnamedScore: rival?.index == index ? rival?.score : nil)
            }
            return gate.decision(for: first, ended: ended, waited: waited)
        }

        #expect(decision(line, ended: false) == .wait)
        #expect(decision([start, weak], ended: false, waited: 4) == .unsure)
        #expect(decision(line, ended: false, waited: 4) == .unsure)
        #expect(decision([start, voice(0.25, 0.45, 3), end]) == .show)
        #expect(decision([start, voice(0.25, 0.45, 3)], ended: false, waited: 4) == .show)
        #expect(decision(line) == .hide)
        #expect(decision([start, weak, end]) == .hide)
        let eight = line + [start, end, start, end]
        #expect(decision(eight) == .hide)
        #expect(decision(eight + [start]) != .hide)
        #expect(decision(line, length: 12) != .hide)
        // Both weak windows agree with the strong ones, but the pooled score is only 0.647.
        #expect(decision([start, weak, end, voice(0.386, 0.64, 4)]) == .show)
        let visitor = SpeakerProfile(name: "Visitor", embedding: voice(0, 0, 3))
        #expect(decision(line, additionalProfiles: [visitor]) == .show)
        #expect(decision(line, rival: (0, 0.35)) != .hide)
        #expect(decision(line, rival: (1, 0.20)) != .hide)
        #expect(decision([weak, start, end, last]) != .hide)
        #expect(decision([start, last, end, weak]) != .hide)
        #expect(decision([start, unrelated, end, last]) == .show)
    }
}
