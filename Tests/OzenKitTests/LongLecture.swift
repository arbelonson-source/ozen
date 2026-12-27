#if DEBUG
import Foundation
import OzenKit

struct LongLecture {
    let recipe: [String: Any]

    init(recipe data: Data) throws {
        recipe = try JSONSerialization.jsonObject(with: data) as! [String: Any]
    }

    private func number(_ key: String) -> Int { (recipe[key] as! NSNumber).intValue }
    private func words(_ key: String) -> [String] { recipe[key] as! [String] }
    private var markers: [String: Any] { recipe["markers"] as! [String: Any] }
    private func marker(_ key: String) -> String { markers[key] as! String }
    private func markerLine(_ key: String) -> Int { (markers[key] as! NSNumber).intValue }

    var lines: Int { number("lines") }
    var startedAt: Double { Double(number("startedAt")) }
    var spanSeconds: Int { number("spanSeconds") }
    var nearEndWord: String { marker("nearEndWord") }
    var hebrewNearEndWord: String { marker("hebrewNearEndWord") }
    var absentWord: String { marker("absentWord") }
    var commonWord: String { marker("commonWord") }
    var expectedCharacters: Int? { (recipe["expected"] as? [String: Any])?["characters"] as? Int }
    var expectedWords: Int? { (recipe["expected"] as? [String: Any])?["words"] as? Int }

    func record(lines count: Int? = nil) -> TranscriptSessionRecord {
        let lines = count ?? self.lines
        var state = UInt64(number("seed"))
        func draw() -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int(state >> 33)
        }
        let speakers = recipe["speakers"] as! [[String: Any]]
        let vocabulary = ["he": words("hebrewWords"), "en": words("englishWords")]
        let numbers = words("numbers")
        var speaker = -1
        var turnLeft = 0
        var segments: [SavedSegment] = []
        for index in 0..<lines {
            if turnLeft == 0 {
                speaker = (speaker + 1) % speakers.count
                turnLeft = 1 + draw() % 4
            }
            turnLeft -= 1
            let who = speakers[speaker]
            let own = who["language"] as! String
            let language = draw() % 5 == 0 ? vocabulary.keys.first { $0 != own }! : own
            var count = 5 + draw() % 10
            if draw() % 4 == 0 { count += draw() % 12 }
            let pool = vocabulary[language]!
            var said: [String] = []
            for _ in 0..<count { said.append(pool[draw() % pool.count]) }
            if draw() % 10 == 0 { said.append(numbers[draw() % numbers.count]) }
            if index == markerLine("nearEndLine") { said.append(nearEndWord) }
            if index == markerLine("hebrewNearEndLine") { said.append(hebrewNearEndWord) }
            let mark = draw() % 8 == 0 ? "?" : "."
            let jitter = draw() % 2000
            segments.append(SavedSegment(
                id: UUID(uuidString: String(format: "00000000-0000-0007-0000-%012x", index))!,
                text: said.joined(separator: " ") + mark,
                speakerName: who["name"] as? String,
                speakerClusterID: (who["clusterID"] as! NSNumber).intValue,
                startTimestamp: startedAt + Double(index * spanSeconds * 1000 / self.lines + jitter) / 1000.0,
                isCommitted: true,
                confidence: 0.8,
                languageCode: language
            ))
        }
        return TranscriptSessionRecord(
            id: UUID(uuidString: "00000000-0000-0007-0000-00000000ffff")!,
            startedAt: startedAt,
            endedAt: startedAt + Double(spanSeconds),
            engine: .homeServer,
            modelVariant: "home server",
            inputName: nil,
            segments: segments,
            languageCode: "he"
        )
    }
}
#endif
