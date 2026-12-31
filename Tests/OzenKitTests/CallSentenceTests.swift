import Foundation
import Testing
@testable import OzenKit

@Suite("The newest sentence of a call, whole")
struct CallSentenceTests {
    private struct Table: Decodable {
        struct Sizes: Decodable { let top: Double, sizes: [Double] }
        struct Growing: Decodable { let name: String, top: Double, largestThatFits: [Double], sizes: [Double], inParts: [Bool] }
        struct Parts: Decodable { let name: String, text: String, wordsThatFit: Int, parts: [String], seconds: [Double] }
        let smallest: Double, step: Double, wordsPerSecond: Double
        let sizes: [Sizes], growing: [Growing], parts: [Parts]
    }

    private static func table() throws -> Table {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/call-sentence.json")
        return try JSONDecoder().decode(Table.self, from: Data(contentsOf: file))
    }

    @Test("both phones use the same numbers and the same sizes")
    func numbers() throws {
        let table = try Self.table()
        #expect(CallSentence.smallest == table.smallest)
        #expect(CallSentence.step == table.step)
        #expect(CallSentence.wordsPerSecond == table.wordsPerSecond)
        #expect(!table.sizes.isEmpty)
        for entry in table.sizes {
            let sizes = CallSentence.sizes(from: entry.top)
            #expect(sizes.count == entry.sizes.count && zip(sizes, entry.sizes).allSatisfy { abs($0 - $1) < 0.01 }, "\(entry.top)")
        }
    }

    @Test("a sentence only steps down while it grows, and goes into parts when nothing holds it")
    func growing() throws {
        for entry in try Self.table().growing {
            var sentence = CallSentence(top: entry.top)
            for (index, largest) in entry.largestThatFits.enumerated() {
                sentence.update { $0 <= largest }
                #expect(abs(sentence.size - entry.sizes[index]) < 0.01, "\(entry.name)")
                #expect(sentence.isInParts == entry.inParts[index], "\(entry.name)")
            }
        }
    }

    @Test("parts begin at the beginning, lose no word, and stay about half a second for each")
    func parts() throws {
        for entry in try Self.table().parts {
            let parts = CallSentence.parts(of: entry.text) { $0.split(separator: " ").count <= entry.wordsThatFit }
            #expect(parts == entry.parts, "\(entry.name)")
            #expect(parts.map(CallSentence.seconds(for:)) == entry.seconds, "\(entry.name)")
        }
    }

    @Test("a part that was read doesn't change as more words come in")
    func earlierPartsStay() {
        let fits: (String) -> Bool = { $0.count <= 20 }
        let long = "the appointment is on tuesday at half past ten in the new building"
        let before = CallSentence.parts(of: long, fits: fits)
        let after = CallSentence.parts(of: long + " next to the pharmacy", fits: fits)
        #expect(before.count > 2)
        #expect(Array(after.prefix(before.count - 1)) == Array(before.dropLast()))
    }
}
