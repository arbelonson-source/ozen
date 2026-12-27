import Foundation
import Testing
@testable import OzenKit

@Suite("A three hour lecture stays within its budgets")
struct LongLectureBudgetTests {
    private let lecture: LongLecture
    private let record: TranscriptSessionRecord

    init() throws {
        lecture = try LongLecture.fromFixtures()
        record = lecture.record()
    }

    private func normalizations(_ body: () throws -> Void) rethrows -> Int {
        let count = TranscriptHistoryStore.SplitCount()
        try TranscriptHistoryStore.$normalizations.withValue(count) { try body() }
        return count.value
    }

    @Test("the lecture is built the same as on Android")
    func builtTheSame() {
        #expect(record.segments.count == 2_000)
        #expect(record.segments.reduce(0) { $0 + $1.text.unicodeScalars.count } == lecture.expectedCharacters)
        #expect(record.segments.reduce(0) { $0 + $1.text.split(separator: " ").count } == lecture.expectedWords)
        #expect(Set(record.segments.compactMap(\.speakerName)).count == 2)
        #expect(Set(record.segments.compactMap(\.languageCode)) == ["he", "en"])
    }

    @Test("looking for a word inside the lecture normalizes each line once, and each voice's name once")
    func searchInsideNormalizesOncePerLine() {
        for word in [lecture.nearEndWord, lecture.hebrewNearEndWord, lecture.absentWord, lecture.commonWord] {
            let first = normalizations { _ = TranscriptHistoryStore.firstMatchingSegmentID(in: record, query: word) }
            let all = normalizations { _ = TranscriptHistoryStore.matchingSegmentIDs(in: record, query: word) }
            #expect(first <= record.segments.count + 3, "first match of \(word) normalized \(first) times")
            #expect(all <= record.segments.count + 3, "all matches of \(word) normalized \(all) times")
        }
    }

    private static let listMilliseconds = 500.0
    private static let openMilliseconds = 500.0
    private static let summaryMilliseconds = 3_000.0
    private static let subtitlesMilliseconds = 1_000.0
    private static let linearAllowance = 8.0

    // Processor time of the calling thread, which a busy machine does not stretch as it does the wall clock.
    // A clock that cannot be read gives no number, so every check on the time fails.
    private func threadMilliseconds() -> Double {
        var time = timespec()
        guard clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time) == 0 else { return .nan }
        return Double(time.tv_sec) * 1000 + Double(time.tv_nsec) / 1e6
    }

    private func milliseconds(_ work: () -> Void) -> Double {
        let began = threadMilliseconds()
        work()
        return threadMilliseconds() - began
    }

    private func medianMilliseconds(_ work: () -> Void) -> Double {
        for _ in 0..<2 { work() }
        return (0..<7).map { _ in milliseconds(work) }.sorted()[3]
    }

    private func medianTimes(_ work: (TranscriptSessionRecord) -> Void) -> (Double, Double) {
        let quarter = lecture.record(lines: 500)
        for _ in 0..<2 {
            work(quarter)
            work(record)
        }

        // Give both timings 2,000 lines of work and alternate which goes first.
        var small: [Double] = []
        var whole: [Double] = []
        func timeQuarter() { small.append(milliseconds { for _ in 0..<4 { work(quarter) } } / 4) }
        func timeWhole() { whole.append(milliseconds { work(record) }) }
        for round in 0..<7 {
            if round.isMultiple(of: 2) {
                timeQuarter()
                timeWhole()
            } else {
                timeWhole()
                timeQuarter()
            }
        }
        return (small.sorted()[3], whole.sorted()[3])
    }

    private func withStore(_ body: (TranscriptHistoryStore, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-long-lecture-budget-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(TranscriptHistoryStore(directoryURL: directory), directory)
    }

    @Test("listing History and searching it for a word near the end or one that is absent never read the lecture back")
    func listAndSearchNeverReadTheLectureBack() throws {
        try withStore { store, directory in
            _ = try store.save(record)
            let file = directory.appendingPathComponent("\(record.id.uuidString).json")
            try Data("not a conversation".utf8).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-3_600)], ofItemAtPath: file.path)
            let readsBefore = store.recordFileReads
            #expect(store.listSummaries().first?.segmentCount == 2_000)
            #expect(store.search(lecture.nearEndWord).count == 1)
            #expect(store.search(lecture.absentWord).isEmpty)
            #expect(store.recordFileReads == readsBefore, "listing and searching read the lecture file \(store.recordFileReads - readsBefore) times")
            for word in [lecture.nearEndWord, lecture.absentWord] {
                let took = medianMilliseconds { _ = store.search(word) }
                #expect(took < Self.listMilliseconds, "searching for \(word) took \(took) ms")
            }
            #expect(medianMilliseconds { _ = store.listSummaries() } < Self.listMilliseconds)
            #expect(store.recordFileReads == readsBefore, "the timed runs read the lecture file \(store.recordFileReads - readsBefore) times")
        }
    }

    @Test("opening reads the file once and shows every line within its budget")
    func openingIsWithinItsBudget() throws {
        try withStore { store, _ in
            _ = try store.save(record)
            var loaded: TranscriptSessionRecord?
            let readsBefore = store.recordFileReads
            let took = medianMilliseconds { loaded = try? store.loadThrowing(id: record.id) }
            #expect(store.recordFileReads - readsBefore == 9, "nine openings read the file \(store.recordFileReads - readsBefore) times")
            #expect(loaded?.segments == record.segments)
            #expect(took < Self.openMilliseconds, "opening took \(took) ms")
        }
    }

    @Test("the summary and the numbers take time in step with the lines and within their budget")
    func summaryAndNumbersAreLinear() {
        let (small, whole) = medianTimes { part in
            _ = HistoryOpening.extras(of: part, query: "", languageCode: "he", isCancelled: { false })
        }
        #expect(whole < Self.summaryMilliseconds, "the summary and numbers took \(whole) ms")
        #expect(whole < small * Self.linearAllowance, "four times the lines took \(whole / small) times as long")
    }

    @Test("sharing as subtitles gives one cue per line, in step with the lines and within its budget")
    func subtitlesAreLinear() {
        let (small, whole) = medianTimes { _ = HistorySubtitles.srt($0, languageCode: "he") }
        let srt = HistorySubtitles.srt(record, languageCode: "he")
        #expect(srt.components(separatedBy: " --> ").count - 1 == record.segments.count)
        #expect(whole < Self.subtitlesMilliseconds, "building the subtitles took \(whole) ms")
        #expect(whole < small * Self.linearAllowance, "four times the lines took \(whole / small) times as long")
    }
}
