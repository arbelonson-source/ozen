import Foundation
import Testing
@testable import OzenKit

@Suite("Recent audio shared cases")
struct RecentAudioSharedCasesTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/recent-audio.json")

    private static func table() throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
    }

    private static func samples(_ values: Any?) -> [Float] {
        (values as! [Any]).map { value in
            if let word = value as? String { return word == "nan" ? .nan : (word == "inf" ? .infinity : -.infinity) }
            return (value as! NSNumber).floatValue
        }
    }

    @Test("every ring keeps the same newest samples, count and total on this platform")
    func rings() throws {
        let rows = try Self.table()["rings"] as! [[String: Any]]
        #expect(rows.count > 10)
        for row in rows {
            let note = row["note"] as! String
            var audio = RecentAudio(seconds: (row["seconds"] as! NSNumber).doubleValue, sampleRate: (row["sampleRate"] as! NSNumber).doubleValue)
            #expect(audio.capacity == row["capacity"] as! Int, "\(note)")
            for op in row["ops"] as! [[String: Any]] {
                if let chunk = op["append"] {
                    audio.append(Self.samples(chunk))
                } else if op["clear"] != nil {
                    audio.clear()
                } else if let tail = op["tail"] as? [Int] {
                    #expect(audio.tail(since: tail[0], maxSamples: tail[1]) == Self.samples(op["expected"]), "\(note): tail \(tail)")
                }
            }
            #expect(audio.samples() == Self.samples(row["expectedSamples"]), "\(note)")
            #expect(audio.count == row["expectedCount"] as! Int && audio.totalAppended == row["expectedTotal"] as! Int, "\(note)")
        }
    }

    @Test("every clip store keeps and drops the same clips on this platform")
    func clips() throws {
        let rows = try Self.table()["clips"] as! [[String: Any]]
        #expect(rows.count > 8)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        func names(_ seconds: Any?) -> [String] {
            (seconds as! [NSNumber]).map { "problem-\(formatter.string(from: Date(timeIntervalSince1970: $0.doubleValue))).wav" }
        }
        for row in rows {
            let note = row["note"] as! String
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-recent-audio-cases-\(UUID())")
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = ProblemAudioStore(directory: directory, keep: row["keep"] as! Int)
            for save in row["saves"] as! [[String: Any]] {
                let count = save["samples"] as! Int
                store.save([Float](repeating: 0.1, count: count), sampleRate: 16_000, at: Date(timeIntervalSince1970: (save["at"] as! NSNumber).doubleValue))
            }
            #expect(store.clips().map(\.lastPathComponent) == names(row["expectedKept"]), "\(note)")
            if let cutoff = row["olderThan"] as? NSNumber {
                #expect(store.deleteClips(olderThan: cutoff.doubleValue) == row["expectedDeleted"] as! Int, "\(note)")
                #expect(store.clips().map(\.lastPathComponent) == names(row["expectedAfter"]), "\(note): after")
            }
        }
    }
}
