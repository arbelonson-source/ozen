import Foundation
import Testing
@testable import OzenKit

@Suite("Reading a recent caption aloud")
struct HiddenVoiceRepeatTests {
    private struct Example: Decodable {
        let shown: String
        let candidate: String
        let expected: Bool
    }

    private func line(_ text: String = "Please leave the package by the door", at time: Double = 50, committed: Bool = true) -> TranscriptSegment {
        TranscriptSegment(id: UUID(), text: text, isCommitted: committed, speakerClusterID: nil, startTimestamp: time - 1, lastUpdateTimestamp: time)
    }

    @Test("Both phones recognize the same readbacks and keep distinct replies")
    func sharedExamples() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/logic/hidden-voice-repeat.json")
        let examples = try JSONDecoder().decode([Example].self, from: Data(contentsOf: file))
        #expect(examples.count >= 20)
        for example in examples {
            let matches = HiddenVoice.isReadback(line(example.candidate), shown: [line(example.shown)], now: 52)
            #expect(matches == example.expected, "\(example.shown) → \(example.candidate)")
        }
    }

    @Test("Only reader evidence allows a short exact readback, with the same time and number safeguards")
    func shortReadback() {
        let shown = line("בוקר טוב!")
        let pending = line("בּוֹקֶר טוב", at: 70)
        #expect(!HiddenVoice.isReadback(pending, shown: [shown], now: 70))
        #expect(HiddenVoice.isReadback(pending, shown: [shown], now: 70, hasReaderEvidence: true))
        #expect(!HiddenVoice.isReadback(pending, shown: [shown], now: 70.01, hasReaderEvidence: true))
        #expect(!HiddenVoice.isReadback(line("בוקר"), shown: [shown], now: 70, hasReaderEvidence: true))
        #expect(HiddenVoice.isReadback(line("YES"), shown: [line("Yes!")], now: 70, hasReaderEvidence: true))
        #expect(!HiddenVoice.isPossiblePrefix(line("Ye"), shown: [line("Yes!")], now: 70))
        #expect(HiddenVoice.isPossiblePrefix(line("Ye"), shown: [line("Yes!")], now: 70, hasReaderEvidence: true))
        #expect(!HiddenVoice.isPossiblePrefix(line("At 10"), shown: [line("At 10:30")], now: 70, hasReaderEvidence: true))
        #expect(!HiddenVoice.isReadback(line("At 10:35"), shown: [line("At 10:30")], now: 70, hasReaderEvidence: true))
        for text in ["...", "%", "10:30"] {
            #expect(!HiddenVoice.isReadback(line(text), shown: [line(text)], now: 70, hasReaderEvidence: true))
        }
    }

    @Test("A short whole number needs reader evidence and a complete, unchanged match")
    func numberReadback() {
        let shown = [line("42")]
        #expect(!HiddenVoice.isReadback(line("42"), shown: shown, now: 51))
        #expect(HiddenVoice.isReadback(line("42"), shown: shown, now: 51, hasReaderEvidence: true))
        #expect(HiddenVoice.isReadback(line("٤٢"), shown: [line("٤٢")], now: 51, hasReaderEvidence: true))
        #expect(!HiddenVoice.isPossiblePrefix(line("4"), shown: shown, now: 51, hasReaderEvidence: true))
        for other in ["-42", "42%", "42.5", "4 2", "43", "042", "*42#"] {
            #expect(!HiddenVoice.isReadback(line(other), shown: shown, now: 51, hasReaderEvidence: true))
        }
    }

    @Test("A pending candidate can repeat an earlier public line, never itself or another draft")
    func publicOnly() {
        let pending = line(at: 54, committed: false)
        var same = pending
        same.isCommitted = true
        #expect(!HiddenVoice.isReadback(pending, shown: [], now: 54))
        #expect(!HiddenVoice.isReadback(pending, shown: [same], now: 54))
        #expect(!HiddenVoice.isReadback(pending, shown: [line(committed: false)], now: 54))
        #expect(HiddenVoice.isReadback(pending, shown: [line()], now: 54))
        var provisional = line()
        provisional.isProvisionalCommit = true
        #expect(HiddenVoice.isReadback(pending, shown: [provisional], now: 54))
    }

    @Test("A provisional prefix can end inside a word but never inside a number")
    func possiblePrefix() {
        let train = "The train leaves at 10:30"
        func possible(_ text: String, shown: TranscriptSegment) -> Bool {
            var pending = line(text, at: 70)
            pending.isProvisionalCommit = true
            return HiddenVoice.isPossiblePrefix(pending, shown: [shown], now: 70)
        }
        for prefix in ["The", "THE train lea", "The train leaves at", train] {
            #expect(possible(prefix, shown: line(train)))
        }
        for other in ["...", "The bus lea", "The train leaves at 10", "The train leaves at 10:35", train + " tomorrow"] {
            #expect(!possible(other, shown: line(train)))
        }
        #expect(possible("בּוֹקֶר טו", shown: line("בוקר טוב אנחנו יוצאים עכשיו")))
        #expect(possible("请把这个包裹", shown: line("请把这个包裹放在门口旁边")))
        #expect(!possible("The", shown: line("The train")))
        #expect(!possible("The", shown: line(train, at: 49.99)))
        #expect(!possible("The", shown: line(train, committed: false)))
        #expect(!HiddenVoice.isReadback(line("The train leaves at"), shown: [line(train)], now: 70))
    }

    @Test("Only the last four public captions and the last twenty seconds count")
    func recentOnly() {
        let pending = line(at: 70)
        let newer = (1...4).map { line("Other text", at: 50 + Double($0)) }
        #expect(HiddenVoice.isReadback(pending, shown: [line()] + Array(newer.prefix(3)), now: 70))
        #expect(!HiddenVoice.isReadback(pending, shown: [line()] + newer, now: 70))
        #expect(!HiddenVoice.isReadback(pending, shown: [line(at: 49.99)], now: 70))
        #expect(!HiddenVoice.isReadback(pending, shown: [line(at: 70.01)], now: 70))
        #expect(!HiddenVoice.isReadback(pending, shown: [line(at: .nan)], now: 70))
        #expect(HiddenVoice.isReadback(pending, shown: [line(at: 70)], now: 70))
    }
}
