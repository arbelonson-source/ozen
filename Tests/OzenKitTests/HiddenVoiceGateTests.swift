import Foundation
import Testing
@testable import OzenKit

@Suite("Publishing captions with a hidden reader")
struct HiddenVoiceGateTests {
    private let reader = SpeakerProfile(name: "Reader", embedding: [1, 0], hidden: true)
    private let guest: [Float] = [0, 1]
    private let first = UUID()
    private let next = UUID()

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
}
