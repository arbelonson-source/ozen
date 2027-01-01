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
    private let recovery: URL
    private let pending: [Target]
    private let journal: SessionJournal?
    private let clips: ProblemAudioStore?

    init(directory: URL, journal: SessionJournal?, clips: ProblemAudioStore?, adding targets: [Target], retryFile: URL? = nil, endForOpenWindow: (TimeInterval) -> TimeInterval) throws {
        self.journal = journal
        self.clips = clips
        url = retryFile ?? directory.appendingPathComponent(".pending-caption-removals")
        recovery = url.appendingPathExtension("recovery")
        let saved: [Target]
        do {
            saved = try JSONDecoder().decode([Target].self, from: Data(contentsOf: url))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            saved = []
        } catch is DecodingError {
            saved = try JSONDecoder().decode([Target].self, from: Data(contentsOf: recovery))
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
            var bounded = target
            if let start = target.start {
                if target.end == nil { closedWindow = true }
                let end = target.end ?? endForOpenWindow(start)
                bounded.end = min(end, TranscriptSessionSummary.journalTime(end))
            }
            return bounded
        }
        if !targets.isEmpty || closedWindow {
            try JSONEncoder().encode(pending + targets).write(to: url, options: .privateFile)
        }
    }

    static func clean(_ targets: [Target], in journal: SessionJournal?, clips: ProblemAudioStore?, checkOnlyBefore cutoff: TimeInterval? = nil) -> Bool {
        let ids = Set(targets.compactMap { UUID(uuidString: $0.stem) })
        var windows = targets.compactMap { target in target.start.map { (start: $0, end: target.end) } }
        if let cutoff, windows.count < targets.count {
            windows.append((start: -.infinity, end: cutoff))
        }
        let linesGone = journal?.removeCaptionLines(ids: ids, windows: windows, checkOnly: cutoff != nil) ?? true
        guard let clips else { return linesGone }
        return (cutoff == nil ? clips.deleteClips(of: ids) : !clips.hasClips(of: ids)) && linesGone
    }

    @discardableResult
    func finish(deleted: [Target], log: (String) -> Void) -> Bool {
        if Self.clean(pending + deleted, in: journal, clips: clips) {
            _ = unlink(recovery.path)
            try? FileManager.default.removeItem(at: url)
            return true
        }
        do {
            try JSONEncoder().encode(pending + deleted).write(to: recovery, options: .privateFile)
        } catch {
            log("could not save a second copy of pending cleanup")
        }
        log("journal cleanup will retry")
        return false
    }
}
