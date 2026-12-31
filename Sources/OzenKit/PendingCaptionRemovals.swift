import Foundation

struct PendingCaptionRemovals {
    struct Target: Codable {
        let stem: String
        let start: TimeInterval?
        var end: TimeInterval?

        init(stem: String, summary: TranscriptSessionSummary?, next: TimeInterval?) {
            self.stem = stem
            let window = summary?.journalWindow(running: false, nextStartedAt: next)
            start = window?.start
            end = window?.end
        }
    }

    private let url: URL
    private let pending: [Target]
    private let journal: SessionJournal

    init(directory: URL, journal: SessionJournal, adding targets: [Target], endForOpenWindow: (TimeInterval) -> TimeInterval) throws {
        self.journal = journal
        url = directory.appendingPathComponent(".pending-caption-removals")
        let saved: [Target]
        do {
            saved = try JSONDecoder().decode([Target].self, from: Data(contentsOf: url))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            saved = []
        }
        var closedWindow = false
        pending = try saved.filter { target in
            guard UUID(uuidString: target.stem) != nil else { return false }
            do {
                _ = try FileManager.default.attributesOfItem(atPath: directory.appendingPathComponent(target.stem + ".json").path)
                return false
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                return true
            }
        }.map { target in
            // An older expiry may have been the last conversation then.
            var bounded = target
            if let start = target.start {
                if target.end == nil { closedWindow = true }
                let end = target.end ?? endForOpenWindow(start)
                bounded.end = min(end, TranscriptSessionSummary.journalTime(end))
            }
            return bounded
        }
        // Persist a legacy bound before another failed rewrite can lose it.
        if !targets.isEmpty || closedWindow {
            try JSONEncoder().encode(pending + targets).write(to: url, options: .privateFile)
        }
    }

    func finish(deleted: [Target], log: (String) -> Void) {
        let all = pending + deleted
        let ids = Set(all.compactMap { UUID(uuidString: $0.stem) })
        let windows = all.compactMap { target in target.start.map { (start: $0, end: target.end) } }
        if journal.removeCaptionLines(ids: ids, windows: windows) {
            try? FileManager.default.removeItem(at: url)
        } else {
            log("journal cleanup will retry")
        }
    }
}
