import Foundation
import Testing
@testable import OzenKit

@Suite("How long the call screen stays")
struct CallScreenStayTests {
    private struct Cases: Decodable {
        struct Today: Decodable { let simple: Double?; let card: Double? }
        struct Chosen: Decodable { let choice: Int; let seconds: Double? }
        struct Times: Decodable { let note: String; let ending: String; let simple: Bool; let choice: Int; let words: [Double]; let wordsIn: Double; let goes: Double? }
        struct Close: Decodable { let after: Double; let counts: Bool }
        let choices: [Int]
        let standard: Int
        let untilClosed: Int
        let closeWaits: Double
        let covers: [String]
        let today: [String: Today]
        let chosen: [Chosen]
        let times: [Times]
        let close: [Close]
    }

    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/call-end.json")
    private let cases: Cases
    private let saved: [[String: Any]]

    init() throws {
        let data = try Data(contentsOf: Self.file)
        cases = try JSONDecoder().decode(Cases.self, from: data)
        saved = try #require((JSONSerialization.jsonObject(with: data) as? [String: Any])?["saved"] as? [[String: Any]])
    }

    @Test("both phones offer the same times, and today's stays the one nobody has to choose")
    func choices() {
        #expect(CallScreenStay.choices == cases.choices)
        #expect(CallScreenStay.standard == cases.standard)
        #expect(CallScreenStay.untilClosed == cases.untilClosed)
        #expect(CallScreenStay.closeWaits == cases.closeWaits)
        #expect(CallSettings().callScreenStaysSeconds == cases.standard)
    }

    @Test("without a choice every ending keeps its time; a choice counts after an answered call that was hung up, on both screens alike")
    func stays() throws {
        #expect(Set(cases.today.keys) == Set(CallEnding.allCases.map { "\($0)" }))
        #expect(cases.chosen.map(\.choice) == cases.choices.filter { $0 != cases.standard })
        for ending in CallEnding.allCases {
            let today = try #require(cases.today["\(ending)"])
            for none in [cases.standard, 7, -2] {
                #expect(ending.hidesAfter(simple: true, stays: none) == today.simple, "\(ending) \(none)")
                #expect(ending.hidesAfter(simple: false, stays: none) == today.card, "\(ending) \(none)")
            }
            for chosen in cases.chosen {
                let covered = cases.covers.contains("\(ending)")
                #expect(ending.hidesAfter(simple: true, stays: chosen.choice) == (covered ? chosen.seconds : today.simple), "\(ending) \(chosen.choice)")
                #expect(ending.hidesAfter(simple: false, stays: chosen.choice) == (covered ? chosen.seconds : today.card), "\(ending) \(chosen.choice)")
            }
        }
    }

    @Test("last words that still come start the time again, and nothing closes over them")
    func times() throws {
        for one in cases.times {
            let ending = try #require(CallEnding.allCases.first { "\($0)" == one.ending })
            var timer = CallEndTimer(ending, simple: one.simple, stays: one.choice, wordsMayCome: one.wordsIn > 0)
            func isGone(_ time: Double) -> Bool { timer.goesAt.map { $0 <= time } ?? false }
            for word in one.words where !isGone(word) { timer.wordsCame(at: word) }
            if !isGone(one.wordsIn) { timer.wordsAreIn(at: one.wordsIn) }
            #expect(timer.goesAt == one.goes, "\(one.note)")
        }
    }

    @Test("a second tap meant for Hang up doesn't close the screen, and every later one does")
    func close() {
        let touches = FirstTouches(since: 100, unheardFor: CallScreenStay.closeWaits)
        for tap in cases.close { #expect(touches.count(at: 100 + tap.after) == tap.counts, "\(tap.after)") }
    }

    @Test("what a saved file says is read the same on both phones, and saved again as it was read")
    func savedChoices() throws {
        #expect(saved.count > 10)
        for one in saved {
            let note = one["note"] as? String ?? "", reads = try #require(one["reads"] as? Int)
            let calls = try #require(one["calls"] as? [String: Any])
            let settings = try JSONDecoder().decode(AppSettings.self, from: JSONSerialization.data(withJSONObject: ["calls": calls]))
            #expect(settings.calls.callScreenStaysSeconds == reads, "\(note)")
            #expect(settings.calls.usesSimpleScreen == (calls["usesSimpleScreen"] as? Bool ?? false), "\(note)")
            #expect(settings.calls.callerVoice.rawValue == (calls["callerVoice"] as? String ?? "ear"), "\(note)")
            let again = try JSONEncoder().encode(settings)
            #expect(String(decoding: again, as: UTF8.self).contains(#""callScreenStaysSeconds":\#(reads)"#), "\(note)")
            #expect(try JSONDecoder().decode(AppSettings.self, from: again) == settings, "\(note)")
        }
    }

    @Test("each choice has a name of its own, in every language")
    func names() {
        for language in UILanguage.allCases {
            Localization.$override.withValue(language) {
                let names = cases.choices.map(CallScreenStay.name)
                #expect(Set(names).count == names.count && !names.contains(""), "\(language) \(names)")
            }
        }
        Localization.$override.withValue(.english) {
            #expect(cases.choices.map(CallScreenStay.name) == ["Not at all", "5 seconds", "10 seconds", "30 seconds", "1 minute", "Until it’s closed"])
        }
    }
}
