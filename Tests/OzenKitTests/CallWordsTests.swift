import Foundation
import Testing
@testable import OzenKit

@Suite("The words of a call, flowing")
struct CallWordsTests {
    private struct Table: Decodable {
        struct Size: Decodable { let largest: Double, room: Double, sideways: Bool, large: Bool, size: Double }
        struct Shown: Decodable { let name: String, room: Double, lineHeight: Double, paragraphs: [Int], shown: Int }
        let wholeLines: Int, wholeLinesLarge: Int, wholeLinesSideways: Int
        let largeCaptions: Double, smallest: Double, paragraphGap: Double, pauseSeconds: Double, spokenWordsPerSecond: Double, returnsAfterSeconds: Double
        struct Paragraph: Decodable {
            struct Step: Decodable { let text: String, lines: [String], finish: Bool? }
            let name: String, room: Int, steps: [Step]
        }
        let sizes: [Size], shown: [Shown], lines: [Paragraph]
    }

    private static func data() throws -> Data {
        try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/call-words.json"))
    }

    @Test("both phones use the same numbers")
    func numbers() throws {
        let table = try JSONDecoder().decode(Table.self, from: Self.data())
        #expect(CallWords.wholeLines == table.wholeLines && CallWords.wholeLinesSideways == table.wholeLinesSideways)
        #expect(CallWords.wholeLinesLarge == table.wholeLinesLarge && CallWords.largeCaptions == table.largeCaptions)
        #expect(CallWords.smallest == table.smallest && CallWords.paragraphGap == table.paragraphGap)
        #expect(CallWords.pauseSeconds == table.pauseSeconds && CallWords.spokenWordsPerSecond == table.spokenWordsPerSecond)
        #expect(CallWords.returnsAfterSeconds == table.returnsAfterSeconds)
    }

    @Test("the size leaves enough whole lines, and only whole lines are counted")
    func room() throws {
        let table = try JSONDecoder().decode(Table.self, from: Self.data())
        #expect(table.sizes.count >= 8 && table.shown.count >= 6)
        for entry in table.sizes {
            let size = CallWords.size(largest: entry.largest, room: entry.room, sideways: entry.sideways, large: entry.large) { $0 * 1.3 }
            #expect(size == entry.size, "\(entry.largest) in \(entry.room), large \(entry.large)")
        }
        for entry in table.shown {
            #expect(CallWords.linesShown(in: entry.room, lineHeight: entry.lineHeight, paragraphs: entry.paragraphs) == entry.shown, "\(entry.name)")
        }
    }

    @Test("rows that follow without a pause are one paragraph")
    func paragraphs() throws {
        let table = try #require(try JSONSerialization.jsonObject(with: Self.data()) as? [String: Any])
        let cases = try #require(table["rows"] as? [[String: Any]])
        #expect(cases.count >= 7)
        for entry in cases {
            let name = try #require(entry["name"] as? String)
            var ids: [String: UUID] = [:], paragraphs = CallParagraphs()
            func rows(_ list: Any?) throws -> [CallParagraphs.Row] {
                try #require(list as? [[Any]]).map { row in
                    let key = try #require(row[0] as? String), id = ids[key] ?? UUID()
                    ids[key] = id
                    return CallParagraphs.Row(
                        id: id, text: try #require(row[1] as? String),
                        start: try #require(row[2] as? NSNumber).doubleValue, last: try #require(row[3] as? NSNumber).doubleValue
                    )
                }
            }
            var joined = paragraphs.join(try rows(entry["rows"]))
            if entry["then"] != nil { joined = paragraphs.join(try rows(entry["then"])) }
            #expect(joined.map(\.text) == entry["paragraphs"] as? [String], "\(name)")
            #expect(joined.first?.id == ids["a"], "\(name)")
        }
    }

    @Test("a line that has moved up stays as it is, and the lines never get fewer while the words are corrected")
    func lines() throws {
        let table = try JSONDecoder().decode(Table.self, from: Self.data())
        #expect(table.lines.count >= 8)
        for entry in table.lines {
            var lines = CallLines()
            for step in entry.steps {
                lines.update(step.text) { $0.count <= entry.room }
                if step.finish == true { lines.finish() }
                #expect(lines.lines == step.lines, "\(entry.name): \(step.text)")
            }
        }
    }

    @Test("while a long speech comes in word by word, no line above the last ever changes, and no letter is lost")
    func neverMoves() {
        var lines = CallLines(), before: [String] = []
        let words = (0..<200).map { String(repeating: "abcdefgh", count: 1 + $0 % 2).prefix(2 + $0 * 7 % 13) + ($0 % 9 == 8 ? "." : "") }
        for count in 1...words.count {
            let text = words.prefix(count).joined(separator: " ")
            lines.update(text) { $0.count <= 18 }
            #expect(lines.lines.count >= before.count && lines.lines.starts(with: before.dropLast()))
            #expect(lines.lines.joined(separator: " ") == text)
            before = lines.lines
        }
        #expect(before.count > 80)
    }

    @Test("the words of a paragraph never move because more rows come after it")
    func staysPut() {
        var paragraphs = CallParagraphs(), rows: [CallParagraphs.Row] = [], before: [CallParagraphs.Paragraph] = []
        for index in 0..<40 {
            let start = Double(index) * 3 + (index % 9 == 0 ? 4 : 0)
            rows.append(CallParagraphs.Row(id: UUID(), text: "w\(index)", start: start, last: start + 2))
            let now = paragraphs.join(rows)
            #expect(Array(now.dropLast().prefix(max(0, before.count - 1))) == Array(before.dropLast()))
            if let last = before.last, now.count >= before.count { #expect(now[before.count - 1].text.hasPrefix(last.text)) }
            before = now
        }
        #expect(before.count > 2 && before.count < 20)
    }
}
