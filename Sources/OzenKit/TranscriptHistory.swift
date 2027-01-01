import Foundation
import Observation

/// One committed or pending caption line as saved to disk. `speakerName` is
/// a snapshot of whatever was actually shown onscreen at save time (a
/// profile's name, or a generic "dover 2" — "speaker 2") rather than a live
/// reference to a `SpeakerProfile` — a profile can be renamed or deleted
/// later, and history should keep reading the way the conversation actually
/// looked.
public struct SavedSegment: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var text: String
    public var speakerName: String?
    public var speakerClusterID: Int?
    public var startTimestamp: TimeInterval
    /// Seconds from the start of the recording, when the transcriber supplied an end.
    public let recordingEndSeconds: TimeInterval?
    public var isCommitted: Bool
    /// Marked as important while it was said ("what the doctor said about
    /// the pills"), so it can be found again.
    public var isStarred: Bool
    /// The engine's confidence in the line when it was saved. Only a real
    /// number is kept: JSON can't hold "not a number" or infinity, and one
    /// such line made every save of its conversation fail.
    public var confidence: Float? {
        didSet { if let confidence, !confidence.isFinite { self.confidence = nil } }
    }
    /// See `TranscriptSegment.scoredBy`. Lines saved before it existed are
    /// judged by the conversation's engine and model.
    public var scoredBy: CaptionConfidence.Scorer?
    /// The spoken language this line was heard in, which can differ from
    /// its conversation's when the setting changed partway. Lines saved
    /// before it existed follow the conversation's.
    public var languageCode: String?

    public init(
        id: UUID,
        text: String,
        speakerName: String?,
        speakerClusterID: Int?,
        startTimestamp: TimeInterval,
        isCommitted: Bool,
        isStarred: Bool = false,
        confidence: Float? = nil,
        scoredBy: CaptionConfidence.Scorer? = nil,
        languageCode: String? = nil,
        recordingEndSeconds: TimeInterval? = nil
    ) {
        self.id = id
        self.text = text
        self.speakerName = speakerName
        self.speakerClusterID = speakerClusterID
        self.startTimestamp = startTimestamp
        self.recordingEndSeconds = recordingEndSeconds.flatMap { $0.isFinite ? $0 : nil }
        self.isCommitted = isCommitted
        self.isStarred = isStarred
        self.confidence = confidence.flatMap { $0.isFinite ? $0 : nil }
        self.scoredBy = scoredBy
        self.languageCode = languageCode
    }

    private enum CodingKeys: String, CodingKey {
        case id, text, speakerName, speakerClusterID, startTimestamp, isCommitted, isStarred, confidence, scoredBy, languageCode, recordingEndSeconds
    }

    /// Lines saved before stars existed load as not starred. A value the
    /// reader cannot make sense of is left out; the line itself stays.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        text = try container.decode(String.self, forKey: .text)
        speakerName = container.lenient(String.self, forKey: .speakerName)
        speakerClusterID = container.lenient(Int.self, forKey: .speakerClusterID)
        startTimestamp = try container.decode(TimeInterval.self, forKey: .startTimestamp)
        recordingEndSeconds = container.lenient(TimeInterval.self, forKey: .recordingEndSeconds).flatMap { $0.isFinite ? $0 : nil }
        isCommitted = try container.decode(Bool.self, forKey: .isCommitted)
        isStarred = container.lenient(Bool.self, forKey: .isStarred) ?? false
        confidence = container.lenient(Float.self, forKey: .confidence).flatMap { $0.isFinite ? $0 : nil }
        scoredBy = try? container.decodeIfPresent(CaptionConfidence.Scorer.self, forKey: .scoredBy)
        languageCode = container.lenient(String.self, forKey: .languageCode).flatMap(TranscriptSessionRecord.plausibleLanguageCode)
    }
}

/// One captioning session as persisted to disk. `CaptionStabilizer` and
/// `CaptionPipeline` only ever hold the current session in memory, so this
/// is the whole answer to "can I look back at what was said yesterday" —
/// anything meant to survive past the current run has to become one of
/// these first.
public struct TranscriptSessionRecord: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var startedAt: TimeInterval
    public var endedAt: TimeInterval?
    public var engine: TranscriptionEngineKind
    public var modelVariant: String?
    public var inputName: String?
    public var segments: [SavedSegment]
    /// A name the reader gave the conversation ("bikur etzel harofe" — "visit
    /// to the doctor").
    public var title: String?
    /// The title was made by the app (a transcribed recording takes its file
    /// name), not given by the person, so it does not keep the conversation
    /// from being cleared out. Renaming it removes the mark. Records saved
    /// before this existed read as named.
    public var titleIsAutomatic: Bool
    /// The language the conversation was spoken in (the spoken-language
    /// setting when it was first saved). Number highlights and the reading
    /// direction of its lines follow it, not whatever the setting says by
    /// the time it is opened again. Conversations saved before it existed
    /// have none.
    public var languageCode: String?
    /// A recording that was turned into text, not a conversation heard live:
    /// its lines say how far into the recording they were, not what time it
    /// was when the person ran the transcription. Records saved before this
    /// existed read as live conversations.
    public var fromRecording: Bool
    /// The text ends before the recording does: turning it into text
    /// stopped partway, or the end of the file could not be read. Records
    /// saved before this existed read as complete.
    public var cutShort: Bool
    public var wordsFrozen = false
    /// Seconds east of UTC where the conversation took place when it
    /// started. Its clock times and its day follow it, not the zone the phone
    /// is in when it is read or shared. Records saved before this existed
    /// have none and follow the phone's zone.
    public var utcOffsetSeconds: Int?
    /// The zone's name (such as "Asia/Jerusalem") where the conversation
    /// started. A conversation that runs across the night the clocks change
    /// reads each line by the offset the zone had at that line, which the
    /// single offset above cannot say. Records saved before this existed
    /// have none and keep reading by that offset.
    public var timeZoneIdentifier: String?

    public init(
        id: UUID = UUID(),
        startedAt: TimeInterval,
        endedAt: TimeInterval? = nil,
        engine: TranscriptionEngineKind,
        modelVariant: String?,
        inputName: String?,
        segments: [SavedSegment],
        title: String? = nil,
        titleIsAutomatic: Bool = false,
        languageCode: String? = nil,
        fromRecording: Bool = false,
        cutShort: Bool = false,
        utcOffsetSeconds: Int? = nil,
        timeZoneIdentifier: String? = nil
    ) {
        self.id = id
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.engine = engine
        self.modelVariant = modelVariant
        self.inputName = inputName
        self.segments = segments
        self.title = title
        self.titleIsAutomatic = titleIsAutomatic
        self.languageCode = languageCode
        self.fromRecording = fromRecording
        self.cutShort = cutShort
        self.utcOffsetSeconds = utcOffsetSeconds
        self.timeZoneIdentifier = timeZoneIdentifier
    }

    /// Said when a cut-short conversation is opened from History.
    public static var cutShortNote: String {
        tr("התמלול נעצר לפני סוף ההקלטה, ולכן חלק מהטקסט חסר.", "This transcript stops before the end of the recording, so some text is missing.")
    }

    /// How a line's time reads: the time into the recording for a
    /// transcribed recording, the clock time for a live conversation.
    public func timeText(of segment: SavedSegment, utcOffsetSeconds: Int) -> String {
        fromRecording
            ? TranscriptFormats.clock(segment.startTimestamp - startedAt)
            : TranscriptHistoryStore.formattedClockTime(segment.startTimestamp, utcOffsetSeconds: utcOffsetSeconds)
    }

    /// The language to show and export this conversation in: its own, or
    /// the current setting for one saved before the language was kept.
    public func languageCode(orCurrent current: String) -> String {
        languageCode ?? current
    }

    /// The language to show and export one line in: its own, or else the
    /// conversation's.
    public func languageCode(of segment: SavedSegment, orCurrent current: String) -> String {
        segment.languageCode ?? languageCode(orCurrent: current)
    }

    /// The offset to read this conversation's times by: its own, or the
    /// phone's at that moment when it was saved without one.
    public func utcOffsetSeconds(orPhone phone: (TimeInterval) -> Int, at time: TimeInterval) -> Int {
        utcOffsetSeconds(at: time) ?? phone(time)
    }

    /// The conversation's own offset at `time`: its zone's at that moment,
    /// or the one it started with when it has no zone (or one this phone
    /// does not know). Nil for a record saved with neither.
    public func utcOffsetSeconds(at time: TimeInterval) -> Int? {
        Self.zoneOffset(timeZoneIdentifier, at: time) ?? utcOffsetSeconds
    }

    static func zoneOffset(_ identifier: String?, at time: TimeInterval) -> Int? {
        guard time.isFinite, let identifier, let zone = TimeZone(identifier: identifier) else { return nil }
        return zone.secondsFromGMT(for: Date(timeIntervalSince1970: time))
    }

    /// Converts a live in-memory transcript into a saveable record. A
    /// segment whose text is empty (an utterance the engine opened but
    /// never filled in, e.g. right as the app was stopped) carries no
    /// information and is dropped rather than becoming a blank line in
    /// exported text.
    public static func make(
        from segments: [TranscriptSegment],
        speakerName: (TranscriptSegment) -> String?,
        id: UUID,
        startedAt: TimeInterval,
        endedAt: TimeInterval?,
        engine: TranscriptionEngineKind,
        modelVariant: String?,
        inputName: String?,
        starred: Set<UUID> = [],
        languageCode: String? = nil,
        utcOffsetSeconds: Int? = nil,
        timeZoneIdentifier: String? = nil
    ) -> TranscriptSessionRecord {
        let saved = segments.compactMap { segment -> SavedSegment? in
            guard !segment.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return nil
            }
            return SavedSegment(
                id: segment.id,
                text: segment.text,
                speakerName: speakerName(segment),
                speakerClusterID: segment.speakerClusterID,
                startTimestamp: segment.startTimestamp,
                isCommitted: segment.isCommitted,
                isStarred: starred.contains(segment.id),
                confidence: segment.confidence,
                scoredBy: segment.scoredBy,
                languageCode: segment.languageCode
            )
        }
        return TranscriptSessionRecord(
            id: id,
            startedAt: startedAt,
            endedAt: endedAt,
            engine: engine,
            modelVariant: modelVariant,
            inputName: inputName,
            segments: saved,
            languageCode: languageCode,
            utcOffsetSeconds: utcOffsetSeconds,
            timeZoneIdentifier: timeZoneIdentifier
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id, startedAt, endedAt, engine, modelVariant, inputName, segments, title, titleIsAutomatic, languageCode, fromRecording, cutShort, wordsFrozen, utcOffsetSeconds, timeZoneIdentifier
    }

    // Decoding is tolerant of missing keys on the fields a later build
    // could plausibly add or a caller could plausibly omit — the same
    // reasoning as `AppSettings`: an old record on disk must still load
    // rather than losing a whole session to a decode error.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        startedAt = try container.decode(TimeInterval.self, forKey: .startedAt)
        endedAt = container.lenient(TimeInterval.self, forKey: .endedAt)
        // Which engine wrote it only labels the conversation; one this
        // build doesn't know mustn't hide everything that was said.
        engine = container.lenient(TranscriptionEngineKind.self, forKey: .engine) ?? .whisperKit
        modelVariant = container.lenient(String.self, forKey: .modelVariant)
        inputName = container.lenient(String.self, forKey: .inputName)
        // A damaged line is left out; the rest of the conversation loads.
        segments = container.lenientArray(of: SavedSegment.self, forKey: .segments) ?? []
        title = container.lenient(String.self, forKey: .title)
        titleIsAutomatic = container.lenient(Bool.self, forKey: .titleIsAutomatic) ?? false
        // A value the reader cannot make sense of reads as none.
        languageCode = container.lenient(String.self, forKey: .languageCode).flatMap(Self.plausibleLanguageCode)
        fromRecording = container.lenient(Bool.self, forKey: .fromRecording) ?? false
        wordsFrozen = container.lenient(Bool.self, forKey: .wordsFrozen) ?? false
        cutShort = container.lenient(Bool.self, forKey: .cutShort) ?? false
        utcOffsetSeconds = container.lenient(Int.self, forKey: .utcOffsetSeconds).flatMap(Self.plausibleUTCOffset)
        timeZoneIdentifier = container.lenient(String.self, forKey: .timeZoneIdentifier)
    }

    /// Real zones lie within 18 hours of UTC; anything else is damage.
    static func plausibleUTCOffset(_ seconds: Int) -> Int? {
        (-64_800...64_800).contains(seconds) ? seconds : nil
    }

    /// A language tag as the settings write it ("he", "en", "pt-BR"): letters
    /// in non-empty parts joined by hyphens, of a believable length. Anything
    /// else is damage.
    static func plausibleLanguageCode(_ code: String) -> String? {
        let parts = code.split(separator: "-", omittingEmptySubsequences: false)
        let wellFormed = (2...12).contains(code.count) && parts.count <= 4
            && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isLetter) }
        return wellFormed ? code : nil
    }
}

/// One line marked as important, with the conversation it came from.
public extension TranscriptSessionRecord {
    /// The details line under a saved conversation: what wrote it, and
    /// through which microphone. The record keeps the technical model id
    /// (`AppSettings.modelDescription`, which Diagnostics also reads); here
    /// a Whisper id becomes the name the model screen shows, and the home
    /// computer's placeholder, which only repeated the engine in English,
    /// is left out.
    var sourceLine: String { sourceLine(in: Localization.language) }

    func sourceLine(in language: UILanguage) -> String {
        [engine.displayName(in: language), modelName(in: language), inputName]
            .compactMap { $0 }
            .joined(separator: " · ")
    }

    private func modelName(in language: UILanguage) -> String? {
        guard let modelVariant else { return nil }
        switch engine {
        case .whisperKit: return WhisperModelCatalog.option(for: modelVariant)?.displayName(in: language) ?? modelVariant
        case .cloud:
            switch modelVariant {
            case CloudSpeech.fastModel: return "OpenRouter · Gemini Flash Lite"
            case CloudSpeech.accurateModel: return "OpenRouter · Gemini Flash"
            case DeepgramSpeech.model: return "Deepgram · Nova-3"
            case SonioxSpeech.model: return "Soniox"
            case OpenAICompatibleSpeech.openAI.model: return "OpenAI"
            case OpenAICompatibleSpeech.groq.model: return "Groq · Whisper large-v3"
            case ElevenLabsSpeech.model: return "ElevenLabs · Scribe v2"
            case GeminiSpeech.model: return "Google Gemini · Transcribe"
            case SpeechmaticsSpeech.model: return "Speechmatics · Enhanced"
            case AssemblyAISpeech.model: return "AssemblyAI · Universal-3.6 Pro"
            default: return modelVariant
            }
        case .homeServer, .appleSpeech: return nil
        }
    }
}

public struct StarredLine: Sendable, Equatable, Identifiable {
    public let sessionID: UUID
    public let sessionStartedAt: TimeInterval
    public let segment: SavedSegment
    /// The conversation's name, if it was given one.
    public let sessionTitle: String?
    /// What the conversation was recorded with: the line's score is on
    /// that engine's scale.
    public let engine: TranscriptionEngineKind
    /// And with which of the phone's models, whose cutoffs can be its own.
    public let model: String?
    /// The language the conversation was spoken in, when it kept one.
    public let languageCode: String?
    /// See `TranscriptSessionRecord.utcOffsetSeconds`.
    public let utcOffsetSeconds: Int?
    /// See `TranscriptSessionRecord.timeZoneIdentifier`.
    public let timeZoneIdentifier: String?
    public let fromRecording: Bool
    public var recordingPosition: TimeInterval? { fromRecording ? segment.startTimestamp - sessionStartedAt : nil }
    public var id: UUID { segment.id }

    /// See `TranscriptSessionRecord.utcOffsetSeconds(at:)`.
    public func utcOffsetSeconds(at time: TimeInterval) -> Int? {
        TranscriptSessionRecord.zoneOffset(timeZoneIdentifier, at: time) ?? utcOffsetSeconds
    }

    /// The language to show this line in: its own, else its
    /// conversation's, or the current setting when neither was kept.
    public func languageCode(orCurrent current: String) -> String {
        segment.languageCode ?? languageCode ?? current
    }

    /// Whether the line carried the question mark on screen.
    public var isUncertain: Bool {
        CaptionConfidence.isUncertain(segment, engine: engine, model: model)
    }

    public init(sessionID: UUID, sessionStartedAt: TimeInterval, segment: SavedSegment, sessionTitle: String? = nil, engine: TranscriptionEngineKind = .whisperKit, model: String? = nil, languageCode: String? = nil, utcOffsetSeconds: Int? = nil, timeZoneIdentifier: String? = nil, fromRecording: Bool = false) {
        self.sessionID = sessionID
        self.fromRecording = fromRecording
        self.sessionStartedAt = sessionStartedAt
        self.segment = segment
        self.sessionTitle = sessionTitle
        self.engine = engine
        self.model = model
        self.languageCode = languageCode
        self.utcOffsetSeconds = utcOffsetSeconds
        self.timeZoneIdentifier = timeZoneIdentifier
    }
}

/// The starred lines of one saved conversation, under one heading in the
/// starred list: its name, when it was given one, over its day and time.
/// Without the name, two conversations of the same morning looked alike.
public struct StarredConversation: Sendable, Equatable, Identifiable {
    public let sessionID: UUID
    public let startedAt: TimeInterval
    public let title: String?
    public var lines: [StarredLine]
    public var id: UUID { sessionID }

    /// In the order the lines come, each conversation once, with its lines
    /// in their order. A name of only spaces counts as none.
    public static func grouping(_ lines: [StarredLine]) -> [StarredConversation] {
        var result: [StarredConversation] = []
        var index: [UUID: Int] = [:]
        for line in lines {
            if let at = index[line.sessionID] {
                result[at].lines.append(line)
                continue
            }
            let title = line.sessionTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
            index[line.sessionID] = result.count
            result.append(StarredConversation(sessionID: line.sessionID, startedAt: line.sessionStartedAt, title: title?.isEmpty == false ? title : nil, lines: [line]))
        }
        return result
    }
}

public struct ExportAllOutcome: Equatable, Sendable {
    public let wroteAny: Bool
    public let skipped: Int

    public init(wroteAny: Bool, skipped: Int) {
        self.wroteAny = wroteAny
        self.skipped = skipped
    }
}

/// A lightweight stand-in for a `TranscriptSessionRecord` used for listing
/// and searching, so browsing years of history never has to decode every
/// segment of every session just to show a list of dates and previews.
public struct TranscriptSessionSummary: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var startedAt: TimeInterval
    public var endedAt: TimeInterval?
    public var segmentCount: Int
    public var preview: String
    public var engine: TranscriptionEngineKind
    /// The real names that took part, in order of first appearance. Generic
    /// labels ("dover 2" — "speaker 2") say nothing about who was there and are
    /// left out.
    public var speakerNames: [String]
    /// Lines marked as important.
    public var starredCount: Int
    public var title: String?
    /// See `TranscriptSessionRecord.titleIsAutomatic`.
    public var titleIsAutomatic: Bool
    /// When the newest line began. A conversation the app never got to
    /// close (iOS ended the app in the background) has no end time, and
    /// this is the closest thing to one.
    public var lastLineAt: TimeInterval?
    /// The language of the preview line, else the conversation's.
    public var languageCode: String?
    /// See `TranscriptSessionRecord.utcOffsetSeconds`.
    public var utcOffsetSeconds: Int?

    public init(
        id: UUID,
        startedAt: TimeInterval,
        endedAt: TimeInterval?,
        segmentCount: Int,
        preview: String,
        engine: TranscriptionEngineKind,
        speakerNames: [String] = [],
        starredCount: Int = 0,
        title: String? = nil,
        titleIsAutomatic: Bool = false,
        lastLineAt: TimeInterval? = nil,
        languageCode: String? = nil,
        utcOffsetSeconds: Int? = nil
    ) {
        self.id = id
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.segmentCount = segmentCount
        self.preview = preview
        self.engine = engine
        self.speakerNames = speakerNames
        self.starredCount = starredCount
        self.title = title
        self.titleIsAutomatic = titleIsAutomatic
        self.lastLineAt = lastLineAt
        self.languageCode = languageCode
        self.utcOffsetSeconds = utcOffsetSeconds
    }

    /// Up to the last line when the conversation was never closed: the
    /// app ended or was put away mid-conversation, and nothing goes back
    /// to close a record, so its row showed no length forever.
    public var durationSeconds: TimeInterval? {
        guard let end = endedAt ?? lastLineAt else { return nil }
        return max(0, end - startedAt)
    }

    /// See `TranscriptSessionRecord.languageCode(orCurrent:)`.
    public func languageCode(orCurrent current: String) -> String {
        languageCode ?? current
    }

    static func journalTime(_ time: TimeInterval) -> TimeInterval { (time * 100).rounded() / 100 }

    public func journalWindow(running: Bool, nextStartedAt: TimeInterval? = nil) -> (start: TimeInterval, end: TimeInterval?) {
        (Self.journalTime(startedAt), running ? nil : nextStartedAt.map(Self.journalTime))
    }
}

extension TranscriptSessionSummary {
    /// The preview is capped well short of a full segment so a list of
    /// sessions stays scannable at a glance instead of each row wrapping
    /// to several lines.
    static let previewCharacterLimit = 80

    init(summarizing record: TranscriptSessionRecord) {
        let firstNonEmpty = record.segments.first {
            !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        self.init(
            id: record.id,
            startedAt: record.startedAt,
            endedAt: record.endedAt,
            segmentCount: record.segments.count,
            preview: Self.truncatedForPreview(firstNonEmpty?.text ?? ""),
            engine: record.engine,
            speakerNames: Self.realNames(in: record.segments),
            starredCount: record.segments.filter(\.isStarred).count,
            title: record.title,
            titleIsAutomatic: record.titleIsAutomatic,
            lastLineAt: record.segments.map(\.startTimestamp).max(),
            languageCode: firstNonEmpty?.languageCode ?? record.languageCode,
            utcOffsetSeconds: record.utcOffsetSeconds
        )
    }

    /// The offset to read this conversation's times by: its own, or the
    /// phone's at that moment when it was saved without one.
    public func utcOffsetSeconds(orPhone phone: (TimeInterval) -> Int) -> Int {
        utcOffsetSeconds ?? phone(startedAt)
    }

    static func realNames(in segments: [SavedSegment]) -> [String] {
        var seen = Set<String>()
        var names: [String] = []
        for segment in segments {
            guard let name = segment.speakerName?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty, !isGenericLabel(name), !seen.contains(name)
            else { continue }
            seen.insert(name)
            names.append(name)
        }
        return names
    }

    /// The name chosen above the history list, after it loaded `found`. A
    /// name none of every conversation holds any more (its last one was
    /// deleted) is dropped, or it would filter everything out with no chip
    /// left to clear it. A search that finds none of theirs keeps it: the
    /// list then says nothing was found, instead of quietly showing other
    /// people's conversations under her search.
    public static func speakerFilter(_ filter: String?, keptAfterLoading found: [TranscriptSessionSummary], everyConversation: Bool) -> String? {
        guard let filter else { return nil }
        guard everyConversation else { return filter }
        return found.contains { $0.speakerNames.contains(filter) } ? filter : nil
    }

    /// Named speakers across `summaries`, most-appeared first, ties broken
    /// alphabetically, for a short list of filter chips above a history
    /// list a person can actually scan.
    public static func topSpeakerNames(in summaries: [TranscriptSessionSummary], limit: Int = 8) -> [String] {
        var counts: [String: Int] = [:]
        var order: [String] = []
        for summary in summaries {
            for name in Set(summary.speakerNames) {
                if counts[name] == nil { order.append(name) }
                counts[name, default: 0] += 1
            }
        }
        return order
            .sorted { counts[$0]! != counts[$1]! ? counts[$0]! > counts[$1]! : $0 < $1 }
            .prefix(limit)
            .map { $0 }
    }

    /// "dover 3" ("speaker 3"), "dover lo yadu'a" ("unknown speaker"), in
    /// any of the app's languages.
    public static func isGenericLabel(_ name: String) -> Bool {
        if isUnknownSpeakerLabel(name) { return true }
        return numberedLabels.contains { prefix, suffix in
            name.hasPrefix(prefix) && name.hasSuffix(suffix) && name.count > prefix.count + suffix.count
                && Int(name.dropFirst(prefix.count).dropLast(suffix.count)) != nil
        }
    }

    /// Checked against every language's text, not the current language's
    /// `EmbeddingClusterer.unknownSpeakerName`: a saved line keeps the
    /// placeholder of the language it was saved in (SavedSegment.speakerName
    /// is a snapshot), so the current language alone stops recognizing it
    /// the moment the language is switched.
    public static func isUnknownSpeakerLabel(_ name: String) -> Bool {
        unknownLabels.contains(name)
    }

    private static let unknownLabels = Set(UILanguage.allCases.map { tr("דובר לא ידוע", "Unknown speaker", in: $0) })
    private static let numberedLabels: [(String, String)] = UILanguage.allCases.compactMap { language in
        let marker = "\u{E000}"
        let label = tr("דובר %1", "Speaker %1", args: ["\(marker)"], in: language)
        guard let range = label.range(of: marker) else { return nil }
        return (String(label[..<range.lowerBound]), String(label[range.upperBound...]))
    }

    /// Shared by the default line-1 preview and by `TranscriptHistoryStore`'s
    /// search-result preview, so both read the same length in a history
    /// list row.
    static func truncatedForPreview(_ text: String) -> String {
        guard text.count > previewCharacterLimit else { return text }
        return String(text.prefix(previewCharacterLimit)) + "…"
    }
}

/// What deletions left behind. Each part ends only when its own step works.
private struct DeletionLeftovers: Equatable {
    /// Conversations that should have expired.
    var expired = false
    /// Marked caption lines of deleted conversations.
    var lines = false
    /// Sound of deleted conversations, or past the keep-for time.
    var sound = false
}

/// Shared by every copy of one store. Reading the notice on screen
/// must not wait for a sweep's disk work under the store lock.
@Observable
private final class TranscriptExpiryStatus: @unchecked Sendable {
    private let lock = NSRecursiveLock()
    private var value = DeletionLeftovers()

    var left: DeletionLeftovers {
        get { lock.withLock { value } }
        set { lock.withLock { if value != newValue { value = newValue } } }
    }

    var failed: Bool { left != DeletionLeftovers() }
}

/// An atomic replace of one file by another.
private func moveOverFile(_ from: String, _ to: String) -> Bool {
    rename(from, to) == 0
}

/// Reads and writes `TranscriptSessionRecord`s as one JSON file per session
/// in a caller-supplied directory. Kept file-based and pointed at an
/// injected URL, like `SettingsStore`, purely so tests can use a temp
/// directory instead of touching real app storage — there's no database
/// here, just a folder of small JSON files.
///
/// Next to each conversation sits a tiny summary file in `summaries/`.
/// The history list reads only those, so opening it after a year of daily
/// conversations doesn't decode every line ever captioned. A summary is a
/// cache: if it is missing (a session saved by an older build), older than
/// its conversation, or unreadable, the list rebuilds it from the full
/// record and writes it back.
public struct TranscriptHistoryStore: Sendable {
    private let directoryURL: URL
    private let now: @Sendable () -> Date
    private let memory: TranscriptAutosaveMemory
    private let encodedLines = TranscriptEncodedLines()
    private let searchLines = TranscriptSearchLines()
    private let lock: NSRecursiveLock
    private let expiryStatus = TranscriptExpiryStatus()

    /// Whether a deletion left something behind: an expired conversation, or
    /// marked lines or sound of a deleted one. Kept in memory only.
    public var lastAutomaticExpiryFailed: Bool { expiryStatus.failed }

    /// Test-only: runs between an edit's read of a conversation file and its
    /// write, to let a test land another writer in that gap.
    var betweenPatchReadAndWrite: (@Sendable () -> Void)?

    /// Test-only: runs at each step of a patched save ("copied", "patched",
    /// "verified"); throwing there stands in for a failure at that step.
    var patchStepHook: (@Sendable (String) throws -> Void)?

    /// How many conversations' last saves are remembered (see `save`).
    static let rememberedConversations = 8
    /// The longest an open conversation's History caches wait between
    /// autosaves that rebuild them (see `save`).
    static let cacheRefreshInterval: TimeInterval = 120

    /// Times a save read a conversation file back, and times it rebuilt
    /// History's caches, for tests.
    var conversationReads: Int { memory.reads }
    var cacheRefreshes: Int { memory.refreshes }
    var linesEncoded: Int { encodedLines.encodes }
    /// Bytes the conversation file's saves have written, for tests.
    var conversationBytesWritten: Int { memory.writtenBytes }
    /// Times a load, a listing or a search read a whole conversation file.
    var recordFileReads: Int { memory.recordReads }

    /// Bumped whenever `TranscriptSessionSummary` changes meaning, so
    /// summaries written by an older build are rebuilt instead of trusted.
    static let summaryFormat = 6
    static let summariesFolderName = "summaries"

    private struct CachedSummary: Codable {
        var format: Int
        var summary: TranscriptSessionSummary
    }

    public init(directoryURL: URL, now: @escaping @Sendable () -> Date = { Date() }) {
        self.directoryURL = directoryURL
        self.now = now
        self.lock = TranscriptStoreLocks.lock(forFolder: directoryURL)
        self.memory = TranscriptAutosaveMemory(edits: TranscriptStoreLocks.edits(forFolder: directoryURL))
        retryCacheDeletes()
    }

    private var summariesURL: URL {
        directoryURL.appendingPathComponent(Self.summariesFolderName, isDirectory: true)
    }

    private func fileURL(for id: UUID) -> URL {
        directoryURL.appendingPathComponent("\(id.uuidString).json")
    }

    private func summaryURL(forRecordFile url: URL) -> URL {
        summariesURL.appendingPathComponent(url.lastPathComponent)
    }

    /// The searchable words of one conversation, already lowercased and
    /// stripped of niqqud, one caption line or speaker name per line, then
    /// the same lines as they were said (see `searchableText`). The
    /// format is in the file name, so a future change simply stops
    /// finding the old files and rebuilds them. (v1 also held "speaker 2"
    /// and "unknown speaker" labels; v3 had no lines as said, so a result's
    /// preview showed "10:30" as "1030"; v4 left out a line whose optional
    /// value was damaged, which is kept now; v5 kept Arabic spelling variants
    /// apart, which are folded together now; v6 did not keep each line's
    /// language, so a result's preview was set in the first line's.)
    private func searchTextURL(forRecordFile url: URL) -> URL {
        summariesURL.appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".search-v8.txt")
    }

    /// Search files of earlier formats hold the conversation's words too,
    /// so deleting it deletes them.
    private func olderSearchTextURLs(forRecordFile url: URL) -> [URL] {
        ["v1", "v2", "v3", "v4", "v5", "v6", "v7"].map { summariesURL.appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".search-\($0).txt") }
    }

    /// Saves a session, overwriting any earlier save with the same id —
    /// that's what lets a caller autosave periodically during a live
    /// session and again when it ends, without creating duplicates. A
    /// session with no segments is noise rather than history (the user
    /// opened the app and closed it again) so it's deliberately not
    /// written at all.
    ///
    /// A conversation still being captioned is autosaved from the live
    /// transcript, which knows nothing of a name given to it meanwhile on
    /// the history screen. A save without a title therefore keeps the one
    /// already on disk (read from the small summary file, not the whole
    /// conversation); `rename` is how a title is changed or removed.
    /// A conversation file that is there but can't be read right now makes
    /// the save throw and write nothing (see `readConversation`).
    ///
    /// `updateSearchCaches` skips the summary and search-text files: real
    /// work over every segment, worth skipping when a caller is waiting
    /// synchronously for this save to land (see `TranscriptHistoryWriter`).
    /// Reading the history back without them is unaffected — a missing or
    /// stale cache is already rebuilt from the record the next time
    /// anything asks for it (see `summaries(of:)`).
    ///
    /// While captions run, every twenty-second autosave read the whole
    /// conversation back for its name and source, and rebuilt both caches
    /// from every line: after three hours, a quarter of a second each time,
    /// growing with the talk. The name and source this store last wrote are
    /// remembered instead (and trusted only while the file still has the
    /// date and size of that write), and `throttleCaches` rebuilds the
    /// caches at most every `cacheRefreshInterval`; History rebuilds a stale
    /// one from the conversation when it is opened meanwhile. Only the lines
    /// that are new or changed since this store's last save of the same
    /// conversation are encoded again (see `TranscriptEncodedLines`), or
    /// worked out again for the search text (see `TranscriptSearchLines`);
    /// both files are written whole, as before.
    @discardableResult
    public func save(_ record: TranscriptSessionRecord, updateSearchCaches: Bool = true, throttleCaches: Bool = false, onlyIfPresent: Bool = false) throws -> Bool {
        guard !record.segments.isEmpty else { return false }
        lock.lock()
        defer { lock.unlock() }
        let url = fileURL(for: record.id)
        if onlyIfPresent, !FileManager.default.fileExists(atPath: url.path) { return false }
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let record = try keepingSavedDetails(of: record, at: url)
        let onDisk = memory.remembered(url) != nil ? encodedLines.lastOutput(of: record.id) : nil
        memory.forget(url)
        let data = try encodedLines.encode(record)
        try writeConversation(data, to: url, replacing: onDisk)
        memory.remember(record, at: url)
        guard updateSearchCaches else { return true }
        if throttleCaches, !memory.cacheRefreshDue(url, at: now()) { return true }
        memory.countRefresh()
        // Written after the record, so a fresh summary is never older than
        // its conversation. If this write fails the conversation is still
        // saved; the list just rebuilds the summary next time.
        let written = Self.modificationDate(of: url)
        writeSummary(TranscriptSessionSummary(summarizing: record), forRecordFile: url, recordModifiedAt: written)
        writeSearchText(searchLines.searchableText(of: record), forRecordFile: url, recordModifiedAt: written)
        return true
    }

    /// Writes the conversation file. When the file is known to hold `onDisk`
    /// and the new bytes start the same way (an autosave that added lines
    /// at the end), a copy of the file (a clone on iPhone: no data is
    /// written for it) is patched from where the bytes first differ and
    /// moved over the file, so the swap stays atomic and only the changed
    /// end of a megabytes-long file is written. Any trouble writes the
    /// whole file as before.
    private func writeConversation(_ data: Data, to url: URL, replacing onDisk: Data?) throws {
        if let onDisk, data.count >= Self.patchFloor, let written = patch(url, from: onDisk, to: data) {
            memory.countWritten(written)
            return
        }
        try data.write(to: url, options: .privateFile)
        memory.countWritten(data.count)
    }

    static let patchFloor = 64 * 1024

    private func patchURL(for url: URL) -> URL {
        url.appendingPathExtension("patch")
    }

    private func patch(_ url: URL, from old: Data, to new: Data) -> Int? {
        let common = old.withUnsafeBytes { a in
            new.withUnsafeBytes { b in
                var index = 0
                let limit = min(a.count, b.count)
                while index < limit, a[index] == b[index] { index += 1 }
                return index
            }
        }
        let temporary = patchURL(for: url)
        let manager = FileManager.default
        try? manager.removeItem(at: temporary)
        do {
            try manager.copyItem(at: url, to: temporary)
            try patchStepHook?("copied")
            let handle = try FileHandle(forWritingTo: temporary)
            defer { try? handle.close() }
            guard try handle.seekToEnd() >= UInt64(common) else { throw CocoaError(.fileWriteUnknown) }
            try handle.seek(toOffset: UInt64(common))
            try handle.write(contentsOf: new[(new.startIndex + common)...])
            try handle.truncate(atOffset: UInt64(new.count))
            try handle.synchronize()
            try patchStepHook?("patched")
            if let attributes = privateFileAttributes { try? manager.setAttributes(attributes, ofItemAtPath: temporary.path) }
            guard try Data(contentsOf: temporary, options: .alwaysMapped) == new else { throw CocoaError(.fileWriteUnknown) }
            try patchStepHook?("verified")
            guard moveOverFile(temporary.path, url.path) else { throw CocoaError(.fileWriteUnknown) }
            return new.count - common
        } catch {
            try? manager.removeItem(at: temporary)
            return nil
        }
    }

    /// A patched save that a crash cut short leaves its copy beside the
    /// conversation: a whole conversation's words, never a record. Nothing
    /// reads it, and anything that deletes conversations or lists them
    /// removes it. The folder's lock must be held, so a patch in progress
    /// is never taken for a leftover.
    private func removeLeftoverPatches(of id: UUID? = nil) {
        let manager = FileManager.default
        if let id {
            try? manager.removeItem(at: patchURL(for: fileURL(for: id)))
            return
        }
        for name in (try? manager.contentsOfDirectory(atPath: directoryURL.path)) ?? [] where name.hasSuffix(".json.patch") {
            try? manager.removeItem(at: directoryURL.appendingPathComponent(name))
        }
    }

    /// `record` as `save` writes it: without a title it takes the one the
    /// file has, and it takes the source, language and time zone of the
    /// file's first save. History shows a version waiting for room this way
    /// (see `TranscriptHistoryWriter.loadNow(id:)`). Throws when the file is
    /// there but can't be read right now.
    public func keepingSavedDetails(of record: TranscriptSessionRecord) throws -> TranscriptSessionRecord {
        lock.lock()
        defer { lock.unlock() }
        return try keepingSavedDetails(of: record, at: fileURL(for: record.id))
    }

    private static func takesSavedTitle(_ record: TranscriptSessionRecord, savedTitle: String?, savedIsAutomatic: Bool, cleared: Bool) -> Bool {
        if cleared { return false }
        if record.title == nil { return true }
        return record.titleIsAutomatic && !(savedTitle != nil && savedIsAutomatic)
    }

    private func keepingSavedDetails(of record: TranscriptSessionRecord, at url: URL) throws -> TranscriptSessionRecord {
        var record = record
        let cleared = record.title == ""
        if cleared {
            record.title = nil
            record.titleIsAutomatic = false
        }
        if let remembered = memory.remembered(url) {
            if Self.takesSavedTitle(record, savedTitle: remembered.title, savedIsAutomatic: remembered.titleIsAutomatic, cleared: cleared) {
                record.title = remembered.title
                record.titleIsAutomatic = remembered.titleIsAutomatic
            }
            record.engine = remembered.engine
            record.modelVariant = remembered.modelVariant
            record.inputName = remembered.inputName
            record.languageCode = remembered.languageCode
            record.utcOffsetSeconds = remembered.utcOffsetSeconds
            record.timeZoneIdentifier = remembered.timeZoneIdentifier
        } else if let data = try readConversation(at: url) {
            if (record.title == nil || record.titleIsAutomatic) && !cleared {
                // A save that skipped the caches leaves the summary older than
                // the conversation, so the next save can't trust it: the name
                // is then read from the conversation file itself.
                if let summary = cachedSummary(forRecordFile: url) {
                    if Self.takesSavedTitle(record, savedTitle: summary.title, savedIsAutomatic: summary.titleIsAutomatic, cleared: cleared) {
                        record.title = summary.title
                        record.titleIsAutomatic = summary.titleIsAutomatic
                    }
                } else if let saved = try? JSONDecoder().decode(SavedTitle.self, from: data) {
                    if Self.takesSavedTitle(record, savedTitle: saved.title, savedIsAutomatic: saved.titleIsAutomatic ?? false, cleared: cleared) {
                        record.title = saved.title
                        record.titleIsAutomatic = saved.titleIsAutomatic ?? false
                    }
                }
            }
            // What wrote a conversation is what its first save said, within
            // seconds of its first lines. Later saves (the stop after an engine
            // switch, a rename the next day) stamped it with whatever engine
            // and microphone were in use by then, and History showed those,
            // and judged its uncertain lines by them.
            if let source = try? JSONDecoder().decode(SavedSource.self, from: data) {
                record.engine = source.engine ?? record.engine
                record.modelVariant = source.modelVariant
                record.inputName = source.inputName
                record.languageCode = source.languageCode
                record.utcOffsetSeconds = source.utcOffsetSeconds
                record.timeZoneIdentifier = source.timeZoneIdentifier
            }
        }
        return record
    }

    /// Nil only when there is no such file yet. A file that is there but
    /// can't be read right now (a read error, or iOS keeping it locked
    /// until the first unlock after a restart) throws, and `save` writes
    /// nothing: it would replace the name and source the file holds with
    /// none and this save's. `TranscriptHistoryWriter` keeps the
    /// conversation waiting and tries it again after the next save.
    private func readConversation(at url: URL) throws -> Data? {
        memory.countRead()
        do {
            return try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    private struct SavedTitle: Decodable {
        let title: String?
        let titleIsAutomatic: Bool?

        private enum CodingKeys: String, CodingKey { case title, titleIsAutomatic }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            title = container.lenient(String.self, forKey: .title)
            titleIsAutomatic = container.lenient(Bool.self, forKey: .titleIsAutomatic)
        }
    }

    private struct SavedSource: Decodable {
        let engine: TranscriptionEngineKind?
        let modelVariant: String?
        let inputName: String?
        let languageCode: String?
        let utcOffsetSeconds: Int?
        let timeZoneIdentifier: String?

        private enum CodingKeys: String, CodingKey { case engine, modelVariant, inputName, languageCode, utcOffsetSeconds, timeZoneIdentifier }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            engine = container.lenient(TranscriptionEngineKind.self, forKey: .engine)
            modelVariant = container.lenient(String.self, forKey: .modelVariant)
            inputName = container.lenient(String.self, forKey: .inputName)
            languageCode = container.lenient(String.self, forKey: .languageCode).flatMap(TranscriptSessionRecord.plausibleLanguageCode)
            utcOffsetSeconds = container.lenient(Int.self, forKey: .utcOffsetSeconds).flatMap(TranscriptSessionRecord.plausibleUTCOffset)
            timeZoneIdentifier = container.lenient(String.self, forKey: .timeZoneIdentifier)
        }
    }

    public func load(id: UUID) -> TranscriptSessionRecord? {
        sweepLeftoverPatch(of: id)
        memory.countRecordRead()
        guard let data = try? Data(contentsOf: fileURL(for: id)) else { return nil }
        return Self.decodeRecord(from: data)
    }

    /// As `load(id:)`, but a file that is there and can't be read right now
    /// (a read error, or iOS keeping it locked) throws instead of reading as
    /// no conversation: History's fix of a word then says to try again, not
    /// that the line is gone, and the conversation open there stays on
    /// screen. Nil when there is no such file, or it is damaged for good.
    public func loadThrowing(id: UUID) throws -> TranscriptSessionRecord? {
        sweepLeftoverPatch(of: id)
        let data: Data
        memory.countRecordRead()
        do {
            data = try Data(contentsOf: fileURL(for: id))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
        return Self.decodeRecord(from: data)
    }

    private func sweepLeftoverPatch(of id: UUID) {
        guard lock.try() else { return }
        defer { lock.unlock() }
        removeLeftoverPatches(of: id)
    }

    /// The conversation files in the directory, without reading them.
    private func recordFiles() -> [URL] {
        if lock.try() {
            removeLeftoverPatches()
            lock.unlock()
        }
        return (try? listedRecordFiles()) ?? []
    }

    private func listedRecordFiles() throws -> [URL] {
        let urls = try FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.contentModificationDateKey]
        )
        return urls.filter { $0.pathExtension == "json" }
    }

    /// A file that fails to decode (truncated write, a future format the
    /// current build doesn't understand) comes back nil and is skipped by
    /// the list and search — one bad session must never hide every other.
    private func decodeRecord(at url: URL) -> TranscriptSessionRecord? {
        memory.countRecordRead()
        guard let data = try? Data(contentsOf: url) else { return nil }
        return Self.decodeRecord(from: data)
    }

    /// A file cut off mid-write still gives every whole line before the cut
    /// (see `TornConversationFile`); a complete file that does not decode
    /// is damaged for good and comes back nil.
    private static func decodeRecord(from data: Data) -> TranscriptSessionRecord? {
        if let record = try? JSONDecoder().decode(TranscriptSessionRecord.self, from: data) { return record }
        guard let repaired = repairedRecord(from: data) else { return nil }
        return try? JSONDecoder().decode(TranscriptSessionRecord.self, from: repaired)
    }

    /// Older sorted files put the start after the lines. If the cut lost it,
    /// fall back to the first readable caption's time, including when editing.
    private static func repairedRecord(from data: Data) -> Data? {
        guard let repaired = TornConversationFile.recovered(from: data) else { return nil }
        guard var object = try? JSONSerialization.jsonObject(with: repaired) as? [String: Any],
              object["startedAt"] == nil, let rows = object["segments"] as? [Any] else { return repaired }
        for case let row as [String: Any] in rows {
            guard let bytes = try? JSONSerialization.data(withJSONObject: row),
                  let line = try? JSONDecoder().decode(SavedSegment.self, from: bytes) else { continue }
            object["startedAt"] = line.startTimestamp
            return try? TranscriptEncodedLines.encodeEdited(object)
        }
        return nil
    }

    private static func modificationDate(of url: URL) -> Date? {
        var url = url
        url.removeAllCachedResourceValues()
        return (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    /// A cache file is trusted only if it was written after its conversation.
    private static func isFresh(_ cacheURL: URL, forRecordFile url: URL) -> Bool {
        guard let cacheDate = modificationDate(of: cacheURL),
              let recordDate = modificationDate(of: url)
        else { return false }
        return cacheDate >= recordDate
    }

    private func cachedSummary(forRecordFile url: URL) -> TranscriptSessionSummary? {
        let cacheURL = summaryURL(forRecordFile: url)
        guard Self.isFresh(cacheURL, forRecordFile: url),
              let data = try? Data(contentsOf: cacheURL),
              let cached = try? JSONDecoder().decode(CachedSummary.self, from: data),
              cached.format == Self.summaryFormat,
              cached.summary.segmentCount == 0 || cached.summary.lastLineAt != nil
        else { return nil }
        return cached.summary
    }

    func writeSummary(_ summary: TranscriptSessionSummary, forRecordFile url: URL, recordModifiedAt: Date?) {
        guard let data = try? JSONEncoder().encode(CachedSummary(format: Self.summaryFormat, summary: summary)) else { return }
        try? FileManager.default.createDirectory(at: summariesURL, withIntermediateDirectories: true)
        try? data.write(to: summaryURL(forRecordFile: url), options: .privateFile)
        removeCacheIfConversationChanged(summaryURL(forRecordFile: url), forRecordFile: url, since: recordModifiedAt)
    }

    /// A listing off the main thread can read a conversation just before
    /// it is deleted, or saved again, and write its cache just after. A
    /// cache for a deleted conversation still holds its words; one for an
    /// older version is newer than the file and would pass as fresh. Either
    /// way the cache goes, and the next listing rebuilds it.
    private func removeCacheIfConversationChanged(_ cacheURL: URL, forRecordFile url: URL, since recordModifiedAt: Date?) {
        let now = Self.modificationDate(of: url)
        if now == nil || now != recordModifiedAt {
            removeCache(cacheURL)
        }
    }

    private func cachedSearchText(forRecordFile url: URL) -> String? {
        let cacheURL = searchTextURL(forRecordFile: url)
        guard Self.isFresh(cacheURL, forRecordFile: url),
              let data = try? Data(contentsOf: cacheURL)
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func writeSearchText(_ text: String, forRecordFile url: URL, recordModifiedAt: Date?) {
        try? FileManager.default.createDirectory(at: summariesURL, withIntermediateDirectories: true)
        let written = (try? Data(text.utf8).write(to: searchTextURL(forRecordFile: url), options: .privateFile)) != nil
        removeCacheIfConversationChanged(searchTextURL(forRecordFile: url), forRecordFile: url, since: recordModifiedAt)
        // Only now that the new file is on disk: a failed or interrupted
        // rebuild keeps the old file, so search never loses a conversation.
        // Done per conversation as it is rebuilt, so no folder scan is needed.
        guard written, FileManager.default.fileExists(atPath: searchTextURL(forRecordFile: url).path) else { return }
        for older in olderSearchTextURLs(forRecordFile: url) {
            removeCache(older)
        }
    }

    /// One line per title, caption line and speaker name: first all of
    /// them in the form searches compare (see `normalizedForSearch`), then
    /// `saidMark` on a line of its own, then the same lines as they were
    /// said, for a result's preview. The mark is punctuation, which the
    /// searchable form never holds. After a second mark, each of those
    /// lines' language, empty where none is known.
    static func searchableText(of record: TranscriptSessionRecord, normalizing normalized: (String) -> String = normalizedForSearch) -> String {
        var said: [String] = record.title.map { [$0] } ?? []
        var languages: [String] = record.title == nil ? [] : [record.languageCode ?? ""]
        for segment in record.segments {
            let language = segment.languageCode ?? record.languageCode ?? ""
            said.append(segment.text)
            languages.append(language)
            // Not "speaker 2" or "unknown speaker": searching for "2" found
            // every conversation with a numbered voice.
            if let name = segment.speakerName, !TranscriptSessionSummary.isGenericLabel(name) {
                said.append(name)
                languages.append(language)
            }
        }
        return said.map(normalized).joined(separator: "\n") + "\n" + saidMark + "\n"
            + said.map { $0.replacingOccurrences(of: "\n", with: " ") }.joined(separator: "\n")
            + "\n" + saidMark + "\n" + languages.joined(separator: "\n")
    }

    static let saidMark = "§"

    /// Each voice's name in the form searches compare, worked out once for
    /// a whole conversation: a lecture has two names and two thousand lines.
    private struct NormalizedNames {
        private var seen: [[UInt8]: String] = [:]

        mutating func normalized(_ name: String?) -> String {
            guard let name else { return "" }
            let key = Array(name.utf8)
            if let known = seen[key] { return known }
            let made = TranscriptSessionSummary.isGenericLabel(name) ? "" : TranscriptHistoryStore.normalizedForSearch(name)
            seen[key] = made
            return made
        }
    }

    /// Walk the three sections together only as far as the preview needs.
    /// Empty lines, including a final missing language, keep them aligned.
    struct PreparedSearch {
        let words: String
        let saidText: Substring
        let languageText: Substring

        struct Lines {
            var remaining: Substring?

            mutating func next() -> Substring? {
                guard let text = remaining else { return nil }
                guard let end = text.firstIndex(of: "\n") else {
                    remaining = nil
                    return text
                }
                remaining = text[text.index(after: end)...]
                return text[..<end]
            }
        }

        var said: Lines {
            Self.splits?.add()
            return Lines(remaining: saidText)
        }

        /// Counts the splits while a test looks; nil otherwise.
        @TaskLocal static var splits: SplitCount?
    }

    final class SplitCount: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0

        var value: Int {
            lock.lock()
            defer { lock.unlock() }
            return count
        }

        func add() {
            lock.lock()
            count += 1
            lock.unlock()
        }
    }

    static func preparedSearch(_ text: String) -> PreparedSearch? {
        let separator = "\n" + saidMark + "\n"
        guard let mark = text.range(of: separator), let languages = text.range(of: separator, options: .backwards),
              mark.upperBound <= languages.lowerBound
        else { return nil }
        return PreparedSearch(
            words: String(text[..<mark.lowerBound]),
            saidText: text[mark.upperBound..<languages.lowerBound],
            languageText: text[languages.upperBound...]
        )
    }

    /// Turns saved or typed text into the form both sides of a search are
    /// compared in. A hyphen or Hebrew Maqaf joining two halves of a word
    /// is turned into a space before niqqud is stripped, so "tel-aviv" and
    /// a Maqaf'd "תל־אביב" both split into two words the same way a plain
    /// "tel aviv" does, instead of fusing into one word neither half of a
    /// two-word search can find. Punctuation is turned into a space too,
    /// rather than deleted outright, so dictation punctuation ("כדורים?")
    /// or Hebrew gershayim quotes ("״רופא״") glued onto a word by voice
    /// dictation or typing don't stop it matching the bare word.
    ///
    /// A mark between two digits is dropped instead, so an amount, a phone
    /// number or a time saved as "2,500", "050-1234567" or "10:30" is
    /// found by "2500", "0501234567" or "1030" too, not split in two.
    /// Counts `normalizedForSearch` while a test looks; nil otherwise.
    @TaskLocal static var normalizations: SplitCount?

    static func normalizedForSearch(_ text: String) -> String {
        normalizations?.add()
        let separated = HebrewText.separatingJoiners(joiningDigitGroups(text.replacingOccurrences(of: "\n", with: " ")))
        let withoutNiqqud = Array(foldingArabicSpelling(strippingNiqqud(separated)).unicodeScalars)
        var withoutPunctuation = String.UnicodeScalarView()
        for (index, scalar) in withoutNiqqud.enumerated() {
            if isMarkInsideHebrewWord(at: index, in: withoutNiqqud) { continue }
            withoutPunctuation.append((CharacterSet.punctuationCharacters.contains(scalar) || CharacterSet.symbols.contains(scalar)) ? " " : scalar)
        }
        return HebrewText.restoringFinalLetters(String(withoutPunctuation).lowercased())
    }

    private static let hebrewLetterMarks: Set<Unicode.Scalar> = ["\u{05F3}", "\u{05F4}", "'", "\"", "\u{2019}"]

    /// A geresh or gershayim, or the apostrophe or quote that stands for it,
    /// between two Hebrew letters ("ג'ון", "צה"ל") is part of the word, not
    /// a space: the line written with it and the search typed without it are
    /// then the same word, and the search typed with it is one word, not two
    /// single letters found apart.
    private static func isMarkInsideHebrewWord(at index: Int, in scalars: [Unicode.Scalar]) -> Bool {
        guard hebrewLetterMarks.contains(scalars[index]), index > 0, index + 1 < scalars.count else { return false }
        return HebrewText.isHebrewLetter(scalars[index - 1]) && HebrewText.isHebrewLetter(scalars[index + 1])
    }

    private static func joiningDigitGroups(_ text: String) -> String {
        let scalars = Array(text.unicodeScalars)
        var kept = String.UnicodeScalarView()
        for (index, scalar) in scalars.enumerated() {
            let betweenDigits = index > 0 && index + 1 < scalars.count
                && CharacterSet.decimalDigits.contains(scalars[index - 1])
                && CharacterSet.decimalDigits.contains(scalars[index + 1])
            if betweenDigits && CharacterSet.punctuationCharacters.contains(scalar) { continue }
            kept.append(scalar)
        }
        return String(kept)
    }

    /// The words of a search, compared the way saved text is: without
    /// niqqud, in lower case. A conversation is found when it holds every
    /// one of them, in any order and on any line, so "rofe kadurim"
    /// ("doctor pills") finds the visit where the doctor spoke about pills
    /// three lines before naming them.
    private static func searchWords(_ query: String) -> [SearchWord] {
        normalizedForSearch(query).split(whereSeparator: \.isWhitespace).map { SearchWord(String($0)) }
    }

    /// One word of a search. Saved text is searched for the word as typed,
    /// which also finds it with a prefix attached ("rofe" finds "la-rofe",
    /// to the doctor). The reverse needs help: a query itself carrying one
    /// of Hebrew's inseparable prefixes — vav ("and"), he ("the"), bet
    /// ("in/with"), lamed ("to"), mem ("from"), shin ("that"), kaf ("as"),
    /// and the everyday two-letter stacks of them (וה, ול, וב, ומ, שה, בה,
    /// לה, מה) — is also looked for with that prefix stripped, so
    /// "la-rofe" or "ve-ha-rofe" (typed with the prefix, as people
    /// naturally do) also finds a bare "rofe". Only stripped when three
    /// letters or more remain underneath, so a short name is not cut down
    /// to something found everywhere.
    ///
    /// Each of those is also looked for with the other number's ending,
    /// which changes the word's last letter so "contains" can't reach it:
    /// "trufa" (medicine) finds "trufot" and "trufat" (medicine of), "makom"
    /// (place) finds "mekomot", and the other way round, "yeladim"
    /// (children) finds "yeled" and "zmanim" (times) finds "zman". Run
    /// over 4,635 broadcast and lecture lines, a singular from an everyday
    /// list found 102 more of them, about nine in ten the same word ("zman"
    /// also finds "muzmanim", invited); a plural finds the singular and
    /// words on the same letters ("she'elot", questions, also finds
    /// "sha'alti", I asked). A word of two letters is left as it is.
    struct SearchWord {
        let forms: [String]
        let asTyped: String
        private let shortened: [String]
        private let allowTypedPrefix: Bool
        var hasVariants: Bool { forms.count > 1 || !shortened.isEmpty }

        /// Longest first, so a two-letter stack is tried whole before its
        /// first letter alone is tried on top of it.
        static let attachedPrefixes: [String] = [
            "וה", "ול", "וב", "ומ", "שה", "בה", "לה", "מה",
            "ו", "ה", "ב", "ל", "מ", "ש", "כ",
        ]

        init(_ word: String) {
            asTyped = word
            forms = Self.expanded([word])
            var stems: [String] = []
            for prefix in Self.attachedPrefixes where word.hasPrefix(prefix) {
                let stem = String(word.dropFirst(prefix.count))
                // Keep shin in short names: dropping it turns Shlomo into "why".
                let minimum = prefix == "\u{05E9}" ? 4 : 3
                if stem.count >= minimum { stems.append(stem) }
            }
            shortened = Self.expanded(stems)
            // When the stem can itself take a prefix, a second prefix
            // indicates a variant. Keep literal names with shorter stems.
            allowTypedPrefix = !stems.contains { $0.count >= 4 }
        }

        private static func expanded(_ words: [String]) -> [String] {
            var forms = words
            for form in forms {
                for other in Self.lastLetterForms(of: form) where !forms.contains(other) {
                    forms.append(other)
                }
            }
            for form in forms {
                for other in Self.numberForms(of: form) where !forms.contains(other) {
                    forms.append(other)
                }
            }
            return forms
        }

        /// The word with its last letter in the other form: a name that ends
        /// in a final letter is looked for with the ordinary one, as it is
        /// written once a suffix follows ("shalom" finds "shlomi", "alon"
        /// finds "aloni"), and one typed with the ordinary letter is looked
        /// for with the final one. Not for a plural in -im, and not for a word
        /// of two letters, so a search for "dan" does not find "dani".
        static func lastLetterForms(of word: String) -> [String] {
            guard word.count >= 3, let last = word.last, !word.hasSuffix("ים") else { return [] }
            let stem = String(word.dropLast())
            if let ordinary = HebrewText.finalLetters[last] { return [stem + String(ordinary)] }
            if let final = finalForms[last] { return [stem + String(final)] }
            return []
        }

        static let finalForms: [Character: Character] = Dictionary(uniqueKeysWithValues: HebrewText.finalLetters.map { ($1, $0) })

        static func numberForms(of word: String) -> [String] {
            guard word.count >= 3, let last = word.last else { return [] }
            var forms: [String] = []
            if last == "ה", word.count >= 4 {
                let stem = String(word.dropLast())
                forms += [stem + "ות", stem + "ת"]
            }
            if let ordinary = HebrewText.finalLetters[last], !word.hasSuffix("ים") {
                let stem = String(word.dropLast()) + String(ordinary)
                forms += [stem + "ים", stem + "ות"]
            }
            for ending in ["ות", "ים"] where word.hasSuffix(ending) && word.count >= 5 {
                let stem = String(word.dropLast(2))
                if ending == "ות" { forms.append(stem + "ה") }
                if let stemLast = stem.last, let final = finalForms[stemLast] {
                    forms.append(String(stem.dropLast()) + String(final))
                } else {
                    forms.append(stem)
                }
            }
            return forms
        }

        func found(in text: String) -> Bool {
            if forms.contains(where: text.contains) { return true }
            guard shortened.contains(where: text.contains) else { return false }
            // A name may start with what looks like a prefix. Match a shortened
            // form as a whole word. Longer stems also allow a different prefix
            // on the saved word, as in "the doctor" and "to the doctor".
            return text.split(whereSeparator: \.isWhitespace).contains { token in
                shortened.contains { Self.matches(token, $0) }
            }
        }

        func needsVariant(in text: String) -> Bool {
            guard hasVariants else { return false }
            return !text.split(whereSeparator: \.isWhitespace).contains {
                Self.matches($0, asTyped, allowPrefix: allowTypedPrefix)
            }
        }

        private static func matches(_ token: Substring, _ form: String, allowPrefix: Bool = true) -> Bool {
            if token == form { return true }
            guard allowPrefix, form.count >= 4, token.hasSuffix(form) else { return false }
            return attachedPrefixes.contains(String(token.dropLast(form.count)))
        }
    }

    private enum LineMatch: Int { case none, variantPartial, partial, variant, all }

    private static func lineMatch(_ words: [SearchWord], in text: String, allowPartial: Bool) -> LineMatch {
        var typed = false
        var variant = false
        var miss = false
        for word in words {
            if word.found(in: text) {
                if word.needsVariant(in: text) { variant = true }
                else { typed = true }
            } else if allowPartial {
                miss = true
            } else {
                return .none
            }
            if typed && miss { return .partial }
        }
        if miss { return variant ? .variantPartial : .none }
        return variant ? .variant : .all
    }

    /// Lines holding every word as typed come first, followed by lines
    /// needing a variant, in spoken order within each group. If no line
    /// holds every word, use the same order for partial matches.
    /// Opening a search result jumps to these.
    public static func matchingSegmentIDs(in record: TranscriptSessionRecord, query: String) -> [UUID] {
        matchingSegmentIDs(in: record, query: query, isCancelled: { false }) ?? []
    }

    /// The same lines, found while checking every 64 lines whether to stop;
    /// stopped, it hands back nothing rather than the lines found so far.
    public static func matchingSegmentIDs(in record: TranscriptSessionRecord, query: String, isCancelled: () -> Bool) -> [UUID]? {
        let words = searchWords(query)
        guard !words.isEmpty else { return [] }
        var holdingAll: [UUID] = []
        var variants: [UUID] = []
        var holdingAny: [UUID] = []
        var partialVariants: [UUID] = []
        var names = NormalizedNames()
        for (index, segment) in record.segments.enumerated() {
            if index % 64 == 0, isCancelled() { return nil }
            let text = normalizedForSearch(segment.text) + "\n" + names.normalized(segment.speakerName)
            switch lineMatch(words, in: text, allowPartial: holdingAll.isEmpty && variants.isEmpty) {
            case .all: holdingAll.append(segment.id)
            case .variant: variants.append(segment.id)
            case .partial: holdingAny.append(segment.id)
            case .variantPartial: partialVariants.append(segment.id)
            case .none: break
            }
        }
        holdingAll.append(contentsOf: variants)
        if !holdingAll.isEmpty { return holdingAll }
        holdingAny.append(contentsOf: partialVariants)
        return holdingAny
    }

    /// The first of `matchingSegmentIDs`, found without reading past it
    /// when a line holds every word as typed.
    public static func firstMatchingSegmentID(in record: TranscriptSessionRecord, query: String) -> UUID? {
        let words = searchWords(query)
        guard !words.isEmpty else { return nil }
        var best = LineMatch.none
        var first: UUID?
        var names = NormalizedNames()
        for segment in record.segments {
            let text = normalizedForSearch(segment.text) + "\n" + names.normalized(segment.speakerName)
            let match = lineMatch(words, in: text, allowPartial: best.rawValue < LineMatch.partial.rawValue)
            guard match.rawValue > best.rawValue else { continue }
            if match == .all { return segment.id }
            best = match
            first = segment.id
        }
        return first
    }

    public func listSummaries() -> [TranscriptSessionSummary] {
        retryCacheDeletes()
        return summaries(of: recordFiles())
    }

    public func listForExport() -> (summaries: [TranscriptSessionSummary], unreadable: Int) {
        let files = recordFiles().filter { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) != nil }
        let listed = summaries(of: files)
        return (listed, files.count - listed.count)
    }

    /// Summaries of the conversations whose file was written at or after
    /// `cutoff`. Checking a file's date is far cheaper than opening it, so
    /// "what was being saved in the last half hour" doesn't read a year of
    /// history at launch.
    public func summaries(modifiedSince cutoff: TimeInterval) -> [TranscriptSessionSummary] {
        let recent = recordFiles().filter { url in
            guard let modified = Self.modificationDate(of: url) else { return true }
            return modified.timeIntervalSince1970 >= cutoff
        }
        return summaries(of: recent)
    }

    private func summaries(of files: [URL]) -> [TranscriptSessionSummary] {
        files.compactMap { summaryForListing($0) }.sorted { $0.startedAt > $1.startedAt }
    }

    private func summaryForListing(_ url: URL, unreadable: (Data, Date?) -> Void = { _, _ in }) -> TranscriptSessionSummary? {
        if let cached = cachedSummary(forRecordFile: url) { return cached }
        let read = Self.modificationDate(of: url)
        memory.countRecordRead()
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard let record = Self.decodeRecord(from: data) else {
            unreadable(data, read)
            return nil
        }
        let summary = TranscriptSessionSummary(summarizing: record)
        writeSummary(summary, forRecordFile: url, recordModifiedAt: read)
        return summary
    }

    /// Case-insensitive substring search over segment text and speaker
    /// names, with Hebrew niqqud stripped from both the query and the
    /// stored text first. Niqqud is how vowels are written in Hebrew, but
    /// almost nobody types it when searching, and speech engines rarely
    /// emit it either — without stripping it, a search for a plain-typed
    /// word would fail to find a session where the transcript happened to
    /// include the pointed form.
    ///
    /// A matching summary's `preview` is replaced with the line that
    /// actually matched (see `matchingSnippet`), so a search result shows
    /// why it matched instead of always repeating the conversation's
    /// first line — this only changes the copy returned here, never the
    /// cached summary written to disk.
    public func search(_ query: String) -> [TranscriptSessionSummary] {
        let words = Self.searchWords(query)
        guard !words.isEmpty else { return listSummaries() }

        let ranked = words.contains(where: \.hasVariants)
        enum Rank: Int { case sameLine, acrossLines, variant }
        typealias Hit = (summary: TranscriptSessionSummary, rank: Rank)
        func hit(_ summary: TranscriptSessionSummary, in prepared: PreparedSearch) -> Hit {
            var result = summary
            let snippet = Self.matchingSnippet(for: words, in: prepared)
            if let snippet {
                result.preview = snippet.text
                result.languageCode = snippet.languageCode
            }
            if !ranked || snippet?.asTyped == true { return (result, .sameLine) }
            // The best preview can use a variant even when every word
            // occurs as typed elsewhere in the conversation.
            if words.count > 1 && !words.contains(where: { $0.needsVariant(in: prepared.words) }) {
                return (result, .acrossLines)
            }
            return (result, .variant)
        }

        return recordFiles()
            .compactMap { url -> Hit? in
                // Fast path: the conversation's prepared search text says
                // no, or says yes and its summary is ready.
                if let prepared = cachedSearchText(forRecordFile: url).flatMap(Self.preparedSearch) {
                    guard words.allSatisfy({ $0.found(in: prepared.words) }) else { return nil }
                    if let summary = cachedSummary(forRecordFile: url) { return hit(summary, in: prepared) }
                }
                // Slow path, once per conversation: read it whole and write
                // the files that make the next search fast.
                let read = Self.modificationDate(of: url)
                guard let record = decodeRecord(at: url) else { return nil }
                let summary = TranscriptSessionSummary(summarizing: record)
                let text = Self.searchableText(of: record)
                writeSummary(summary, forRecordFile: url, recordModifiedAt: read)
                writeSearchText(text, forRecordFile: url, recordModifiedAt: read)
                guard let prepared = Self.preparedSearch(text), words.allSatisfy({ $0.found(in: prepared.words) }) else { return nil }
                return hit(summary, in: prepared)
            }
            .sorted { $0.rank == $1.rank ? $0.summary.startedAt > $1.summary.startedAt : $0.rank.rawValue < $1.rank.rawValue }
            .map { $0.summary }
    }

    /// Preview the first line of the best match, as it was said and
    /// truncated like a normal preview. Read from prepared search text so a
    /// search never reads a conversation back off disk to build it.
    private static func matchingSnippet(for words: [SearchWord], in prepared: PreparedSearch) -> (text: String, languageCode: String?, asTyped: Bool)? {
        var searchable = PreparedSearch.Lines(remaining: prepared.words[...])
        var said = prepared.said
        var languages = PreparedSearch.Lines(remaining: prepared.languageText)
        var best = LineMatch.none
        var selected: (text: Substring, language: Substring)?
        while let line = searchable.next(), let text = said.next(), let language = languages.next() {
            guard !line.isEmpty else { continue }
            let match = lineMatch(words, in: String(line), allowPartial: best.rawValue < LineMatch.partial.rawValue)
            guard match.rawValue > best.rawValue else { continue }
            best = match
            selected = (text, language)
            if match == .all { break }
        }
        return selected.map {
            (TranscriptSessionSummary.truncatedForPreview(String($0.text)), $0.language.isEmpty ? nil : String($0.language), best == .all)
        }
    }

    /// Every starred line in saved history, newest conversation first and
    /// in spoken order within one. Only conversations whose summary counts
    /// a star are opened.
    public func starredLines() -> [StarredLine] {
        listSummaries()
            .filter { $0.starredCount > 0 }
            .compactMap { load(id: $0.id) }
            .flatMap { record in
                record.segments
                    .filter(\.isStarred)
                    .map { StarredLine(sessionID: record.id, sessionStartedAt: record.startedAt, segment: $0, sessionTitle: record.title, engine: record.engine, model: record.modelVariant, languageCode: record.languageCode, utcOffsetSeconds: record.utcOffsetSeconds, timeZoneIdentifier: record.timeZoneIdentifier, fromRecording: record.fromRecording) }
            }
    }

    /// A saved voice was renamed: every saved conversation that said the
    /// old name now says the new one, so fixing a misspelling reaches the
    /// days before it too, and a search for the new name finds them. A
    /// conversation is checked as raw JSON, so a line this build cannot read
    /// is renamed too. Returns how many conversations changed.
    @discardableResult
    public func renameSpeaker(from oldName: String, to newName: String) throws -> Int {
        guard !oldName.isEmpty, !newName.isEmpty, oldName != newName else { return 0 }
        var changed = 0
        for url in recordFiles() {
            let patched = try patchRecordFile(at: url) { object in
                guard var entries = object["segments"] as? [Any] else { return false }
                var found = false
                for index in entries.indices {
                    guard var line = entries[index] as? [String: Any], line["speakerName"] as? String == oldName else { continue }
                    line["speakerName"] = newName
                    entries[index] = line
                    found = true
                }
                guard found else { return false }
                object["segments"] = entries
                return true
            }
            if patched { changed += 1 }
        }
        return changed
    }

    /// Changes one field of a conversation file in place. The file is
    /// patched as raw JSON, so a line this build cannot read, or a field it
    /// does not know, is written back with its values instead of being
    /// dropped by a decode and re-encode (key order and spacing are not kept). `patch` returns false to leave the
    /// file untouched. Returns whether the file was rewritten.
    /// `throwIfUnreadable`: a file that is there but cannot be read now throws
    /// (a fix then stays queued) instead of being taken for gone.
    private func patchRecordFile(at url: URL, throwIfUnreadable: Bool = false, _ patch: (inout [String: Any]) -> Bool) throws -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let read: Data?
        if throwIfUnreadable, FileManager.default.fileExists(atPath: url.path) {
            read = try Data(contentsOf: url)
        } else {
            read = try? Data(contentsOf: url)
        }
        guard let data = read,
              var object = ((try? JSONSerialization.jsonObject(with: data)) ?? Self.repairedRecord(from: data).flatMap { try? JSONSerialization.jsonObject(with: $0) }) as? [String: Any],
              patch(&object)
        else { return false }
        let patched = try TranscriptEncodedLines.encodeEdited(object)
        betweenPatchReadAndWrite?()
        memory.forget(url)
        try patched.write(to: url, options: .privateFile)
        if let record = try? JSONDecoder().decode(TranscriptSessionRecord.self, from: patched) {
            let written = Self.modificationDate(of: url)
            writeSummary(TranscriptSessionSummary(summarizing: record), forRecordFile: url, recordModifiedAt: written)
            writeSearchText(Self.searchableText(of: record), forRecordFile: url, recordModifiedAt: written)
        }
        return true
    }

    /// Names a saved conversation, or removes its name with an empty one.
    /// `read` runs once the file is read, before the name is written. A file
    /// that is there but can't be read just now throws, as in `replaceText`:
    /// taken for gone, it was named with nothing written, and History said
    /// the name was saved.
    public func rename(id: UUID, title: String, onRead read: () -> Void = {}) throws {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = try patchRecordFile(at: fileURL(for: id), throwIfUnreadable: true) { object in
            read()
            if trimmed.isEmpty {
                object.removeValue(forKey: "title")
            } else {
                object["title"] = trimmed
            }
            if object["titleIsAutomatic"] != nil { object["titleIsAutomatic"] = false }
            return true
        }
    }

    /// Stars a saved line, or takes its star away, after the conversation
    /// ended: a line starred later protects its conversation from being
    /// cleared out just as one starred while it was said does. Returns the
    /// line's new state, or nil when the conversation or line is gone. With
    /// `wanted`, the line takes that state instead of the other one.
    @discardableResult
    public func toggleStar(segmentID: UUID, inSession id: UUID, to wanted: Bool? = nil) throws -> Bool? {
        var state: Bool?
        _ = try patchRecordFile(at: fileURL(for: id)) { object in
            guard var entries = object["segments"] as? [Any],
                  let index = entries.firstIndex(where: { (($0 as? [String: Any])?["id"] as? String).flatMap(UUID.init(uuidString:)) == segmentID }),
                  var line = entries[index] as? [String: Any]
            else { return false }
            let starred = wanted ?? !((line["isStarred"] as? Bool) ?? false)
            line["isStarred"] = starred
            entries[index] = line
            object["segments"] = entries
            state = starred
            return true
        }
        return state
    }

    /// Replaces the text of one saved line (a word fixed by hand), and
    /// writes nothing when the line has those words already. `tried` runs
    /// once the line is found and its words are about to change, before the
    /// write, which can still be refused: a write that wasn't tried says
    /// nothing about room on the phone (see `TranscriptHistoryWriter`).
    public func replaceText(segmentID: UUID, inSession id: UUID, with text: String, onTried tried: () -> Void = {}) throws {
        _ = try patchRecordFile(at: fileURL(for: id), throwIfUnreadable: true) { object in
            guard object["wordsFrozen"] as? Bool != true else { return false }
            guard var entries = object["segments"] as? [Any],
                  let index = entries.firstIndex(where: { (($0 as? [String: Any])?["id"] as? String).flatMap(UUID.init(uuidString:)) == segmentID }),
                  var line = entries[index] as? [String: Any],
                  line["text"] as? String != text
            else { return false }
            tried()
            line["text"] = text
            entries[index] = line
            object["segments"] = entries
            return true
        }
    }

    @discardableResult
    private func removeCache(_ url: URL) -> Bool {
        do {
            try FileManager.default.removeItem(at: url)
            return true
        } catch CocoaError.fileNoSuchFile {
            return true
        } catch {
            NSLog("History cache delete failed: %@", url.lastPathComponent)
            return false
        }
    }

    private func removeCaches(forRecordFile url: URL) {
        removeCache(summaryURL(forRecordFile: url))
        removeCache(searchTextURL(forRecordFile: url))
        for older in olderSearchTextURLs(forRecordFile: url) { removeCache(older) }
    }

    // Atomic writes can leave a copy beside the destination. Give a write
    // in progress the same one-minute grace period as on Android.
    private func removeOldTemporaries(in folder: URL, names: [String]) {
        let cutoff = Date().addingTimeInterval(-60)
        for name in names {
            let atomicCopy = name.hasPrefix(".dat.nosync") && name.wholeMatch(of: /\.dat\.nosync[0-9A-Fa-f]+\.[A-Za-z0-9]{6}/) != nil
            guard atomicCopy || (name.hasPrefix("private-") && name.hasSuffix(".tmp")) else { continue }
            let url = folder.appendingPathComponent(name)
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
                  values.isRegularFile == true, let modified = values.contentModificationDate, modified < cutoff else { continue }
            removeCache(url)
        }
    }

    // An orphan is its own persistent retry request. Only a successful listing
    // can tell us which records are gone. Hold the save lock until removal.
    private func retryCacheDeletes() {
        lock.lock()
        defer { lock.unlock() }
        let fm = FileManager.default
        let files = try? fm.contentsOfDirectory(atPath: directoryURL.path)
        if let files { removeOldTemporaries(in: directoryURL, names: files) }
        guard let caches = try? fm.contentsOfDirectory(atPath: summariesURL.path) else { return }
        removeOldTemporaries(in: summariesURL, names: caches)
        guard let files else { return }
        let records = Set(files)
        for name in caches {
            let stem = String(name.prefix { $0 != "." })
            guard !records.contains(stem + ".json"), UUID(uuidString: stem) != nil else { continue }
            if name == stem + ".json" || (name.hasPrefix(stem + ".search-v") && name.hasSuffix(".txt")) {
                removeCache(summariesURL.appendingPathComponent(name))
            }
        }
    }

    public func delete(id: UUID) throws {
        try delete(id: id, journal: nil, log: { _ in })
    }

    func delete(id: UUID, journal: SessionJournal?, clips: ProblemAudioStore? = nil, log: (String) -> Void) throws {
        lock.lock()
        defer { lock.unlock() }
        let url = fileURL(for: id)
        let exists: Bool
        do {
            _ = try FileManager.default.attributesOfItem(atPath: url.path)
            exists = true
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            exists = false
        }
        var targets: [PendingCaptionRemovals.Target] = []
        var pending: PendingCaptionRemovals?
        if let journal, exists {
            let summaries = manualRemovalSummaries()
            let cutoff = TranscriptSessionSummary.journalTime(now().timeIntervalSince1970)
            let starts = summaries.mapValues { TranscriptSessionSummary.journalTime($0.startedAt) }
            func end(after start: TimeInterval, excluding owner: UUID? = nil) -> TimeInterval {
                guard starts[id] != nil else { return start }
                let next = starts.lazy.filter { $0.key != owner && $0.value >= start }.map(\.value).min()
                return min(cutoff, next ?? (owner == nil ? start : cutoff))
            }
            let summary = summaries[id]
            let next = starts[id].map { end(after: $0, excluding: id) }
            targets = [.init(stem: id.uuidString, summary: summary, next: next)]
            pending = try PendingCaptionRemovals(directory: directoryURL, journal: journal, adding: targets) { end(after: $0) }
        }
        clips?.discard(id)
        memory.forget(url)
        removeLeftoverPatches(of: id)
        encodedLines.forget(id)
        searchLines.forget(id)
        removeCaches(forRecordFile: url)
        if exists {
            do {
                try FileManager.default.removeItem(at: url)
            } catch {
                if clips?.restore(id) == false { expiryStatus.left.sound = true }
                throw error
            }
        }
        if let pending { expiryStatus.left.lines = !pending.finish(deleted: targets, log: log) }
        if let clips { removeSound(in: clips) }
        guard exists, expiryStatus.left.expired || expiryStatus.left.lines,
              let files = try? FileManager.default.contentsOfDirectory(atPath: directoryURL.path),
              !files.contains(where: { $0.hasSuffix(".json") || $0 == ".pending-caption-removals" || $0 == ".pending-expiry-removals" })
        else { return }
        expiryStatus.left.expired = false
        expiryStatus.left.lines = false
    }

    /// Removes the sound of deleted conversations. What can't go shows as a
    /// failed deletion and is tried again at the next sweep.
    func removeSound(in clips: ProblemAudioStore) {
        expiryStatus.left.sound = !clips.emptyTrash()
    }

    // A missing start makes time-only marks ambiguous. Explicit owners
    // still let us clean up that conversation without guessing.
    private func manualRemovalSummaries() -> [UUID: TranscriptSessionSummary] {
        var summaries: [UUID: TranscriptSessionSummary] = [:]
        for file in recordFiles() {
            guard let summary = summaryForListing(file),
                  UUID(uuidString: file.deletingPathExtension().lastPathComponent) == summary.id,
                  summaries[summary.id] == nil else { return [:] }
            summaries[summary.id] = summary
        }
        return summaries
    }

    /// Deletes the conversation files that cannot be read (damaged for good,
    /// or empty) and were last written before `cutoff`: the list skips them,
    /// so nothing else would ever remove the words they may still hold. A
    /// file named in `protected`, or one that cannot be read at this moment
    /// (not the same as damaged), stays. So does a file that is valid JSON
    /// this build cannot decode: a newer build may have written it, and it
    /// may be a conversation kept by choice. Both that and a file that
    /// cannot be deleted are reported to `log` by name, never by content.
    /// The marked caption lines of a deleted file's conversation leave
    /// `journal`. Returns how many went.
    public func deleteUnreadable(modifiedBefore cutoff: TimeInterval, protecting protected: Set<UUID> = [], journal: SessionJournal? = nil, log: (String) -> Void = { _ in }) -> Int {
        deleteExpiredFiles(before: cutoff, protecting: protected, onlyDamaged: true, journal: journal, log: log).count
    }

    private struct HistoryFile {
        let url: URL
        let id: UUID?
        let summary: TranscriptSessionSummary?
        let modified: TimeInterval?

        func expires(before cutoff: TimeInterval, onlyDamaged: Bool) -> Bool {
            if let summary { return !onlyDamaged && !summary.isKeptByChoice && summary.lastActiveAt < cutoff }
            return modified.map { $0 < cutoff } ?? false
        }
    }

    private func retentionFiles(protecting protected: Set<UUID>, cutoff: TimeInterval, log: (String) -> Void) -> [HistoryFile] {
        recordFiles().map { url in
            let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent)
            var damaged: TimeInterval?
            let summary = summaryForListing(url) { data, date in
                guard let modified = date?.timeIntervalSince1970, modified < cutoff else { return }
                if let id, protected.contains(id) { return }
                if (try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) != nil {
                    log("kept, valid JSON this version cannot read: \(url.lastPathComponent)")
                } else {
                    damaged = modified
                }
            }
            return HistoryFile(url: url, id: id, summary: summary, modified: damaged)
        }
    }

    /// Search results have no retention scan. Only a full listing can report zero damaged files.
    public func historyForDisplay(query: String, protecting protected: Set<UUID>) -> (summaries: [TranscriptSessionSummary], damagedDates: [TimeInterval]?, unreadable: Int) {
        guard query.isEmpty else { return (search(query), nil, 0) }
        let files = retentionFiles(protecting: protected, cutoff: .infinity, log: { _ in })
        let summaries = files.compactMap(\.summary).sorted { $0.startedAt > $1.startedAt }
        let unreadable = files.lazy.filter { $0.id != nil && $0.summary == nil }.count
        return (summaries, files.compactMap(\.modified), unreadable)
    }

    func deleteExpiredFiles(before cutoff: TimeInterval, protecting protected: Set<UUID>, onlyDamaged: Bool, journal: SessionJournal?, clips: ProblemAudioStore? = nil, log: (String) -> Void) -> (count: Int, ids: Set<UUID>) {
        lock.lock()
        defer { lock.unlock() }
        retryCacheDeletes()
        var deleted = 0
        var deletedIDs: Set<UUID> = []
        var failed = false
        var soundLost = false
        let files = retentionFiles(protecting: protected, cutoff: cutoff, log: log)
        var expired = files.filter { file in
            if let id = file.id, protected.contains(id) { return false }
            return file.expires(before: cutoff, onlyDamaged: onlyDamaged)
        }
        var pending: PendingCaptionRemovals?
        var targets: [URL: PendingCaptionRemovals.Target] = [:]
        var leftInJournal = false
        if let journal {
            // A shared hundredth gives neither conversation an exclusive time window.
            let starts = files.compactMap { $0.summary.map { TranscriptSessionSummary.journalTime($0.startedAt) } }.sorted()
            // An unreadable neighbour could start inside any inferred window.
            let allStartsKnown = starts.count == files.count
            let next = Dictionary(zip(starts, starts.dropFirst()), uniquingKeysWith: min)
            for file in expired {
                guard let id = file.id else { continue }
                let summary = allStartsKnown && file.summary?.id == id ? file.summary : nil
                targets[file.url] = PendingCaptionRemovals.Target(
                    stem: file.url.deletingPathExtension().lastPathComponent,
                    summary: summary, next: summary.map { next[TranscriptSessionSummary.journalTime($0.startedAt)] ?? cutoff }
                )
            }
            // Reserve the retry record before deleting anything, even when
            // there may not be room for a second copy of the journal.
            do {
                pending = try pendingCleanup(journal, adding: Array(targets.values), log: log) { leftInJournal = true }
            } catch {
                // Without room for a retry, only unmarked conversations can safely go.
                log("could not prepare journal cleanup")
                if !PendingCaptionRemovals.clean(Array(targets.values), in: journal, checkOnlyBefore: cutoff) {
                    log("journal cleanup blocked expiry")
                    failed = true
                    expired.removeAll { file in
                        guard let target = targets[file.url] else { return false }
                        return !PendingCaptionRemovals.clean([target], in: journal, checkOnlyBefore: cutoff)
                    }
                }
            }
        }
        var removed: [PendingCaptionRemovals.Target] = []
        for file in expired {
            let url = file.url
            if let id = file.id { clips?.discard(id) }
            do {
                try FileManager.default.removeItem(at: url)
                deleted += 1
                if let id = file.id {
                    deletedIDs.insert(id)
                    if let target = targets[url] { removed.append(target) }
                    encodedLines.forget(id)
                    searchLines.forget(id)
                }
                memory.forget(url)
                removeCaches(forRecordFile: url)
            } catch {
                failed = true
                if let id = file.id, clips?.restore(id) == false { soundLost = true }
                log("delete failed: \(url.lastPathComponent)")
            }
        }
        if pending?.finish(deleted: removed, log: log) == false { leftInJournal = true }
        // A sweep of damaged files alone says nothing about expired conversations.
        guard !onlyDamaged else { return (deleted, deletedIDs) }
        var left = expiryStatus.left
        left.expired = failed
        // Without a readable record an earlier cleanup is still unfinished.
        if journal == nil || pending != nil { left.lines = leftInJournal }
        if let clips {
            clips.deleteClips(olderThan: cutoff)
            let emptied = clips.emptyTrash()
            left.sound = soundLost || !emptied || !clips.clips(olderThan: cutoff).isEmpty
        }
        expiryStatus.left = left
        return (deleted, deletedIDs)
    }

    private func pendingCleanup(_ journal: SessionJournal, adding targets: [PendingCaptionRemovals.Target], log: (String) -> Void, leftBehind: () -> Void = {}) throws -> PendingCaptionRemovals {
        // Only a legacy open window needs a scan. Without a reliable successor use the ID alone.
        lazy var starts = manualRemovalSummaries().values.map { TranscriptSessionSummary.journalTime($0.startedAt) }
        func reserve(_ items: [PendingCaptionRemovals.Target], at url: URL? = nil) throws -> PendingCaptionRemovals {
            try PendingCaptionRemovals(directory: directoryURL, journal: journal, adding: items, retryFile: url) { start in
                starts.lazy.filter { $0 >= start }.min() ?? start
            }
        }
        let alternate = directoryURL.appendingPathComponent(".pending-expiry-removals")
        let primary: PendingCaptionRemovals
        do {
            primary = try reserve(targets)
        } catch {
            log("using a separate expiry record")
            if expiryStatus.left.lines { leftBehind() }
            return try reserve(targets, at: alternate)
        }
        // Retry any unfinished work even if the original record is usable again.
        if FileManager.default.fileExists(atPath: alternate.path) {
            do { if try !reserve([], at: alternate).finish(deleted: [], log: log) { leftBehind() } }
            catch {
                log("could not read pending expiry")
                if expiryStatus.left.lines { leftBehind() }
            }
        }
        return primary
    }

    func retryJournalCleanup(_ journal: SessionJournal, log: (String) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        do {
            var leftBehind = false
            let pending = try pendingCleanup(journal, adding: [], log: log) { leftBehind = true }
            let finished = pending.finish(deleted: [], log: log)
            expiryStatus.left.lines = !finished || leftBehind
        } catch {
            log("could not read pending journal cleanup")
        }
        expiryStatus.left.expired = false
    }

    /// Also when a file is in the place of a folder above it: nothing can be
    /// saved there, so nothing is left to delete.
    private var historyFolderIsMissing: Bool {
        var info = stat()
        return lstat(directoryURL.path, &info) != 0 && (errno == ENOENT || errno == ENOTDIR)
    }

    public func deleteAll() throws {
        lock.lock()
        defer { lock.unlock() }
        memory.forgetAll()
        encodedLines.forget()
        searchLines.forget()
        // Only a missing history folder counts as empty if listing fails.
        let records: [URL]
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: directoryURL.path)
            guard attributes[.type] as? FileAttributeType == .typeDirectory else { throw CocoaError(.fileReadUnknown) }
            records = try listedRecordFiles()
        } catch where historyFolderIsMissing {
            records = []
        }
        removeLeftoverPatches()
        for url in records {
            try FileManager.default.removeItem(at: url)
        }
        // The caches are rebuilt from the conversations. A folder that can't
        // go at once (a listing writing into it at that moment) must not make
        // deleting fail after the conversations themselves are gone; what
        // can be removed of it is.
        if !removeCache(summariesURL) {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: summariesURL.path)) ?? [] {
                removeCache(summariesURL.appendingPathComponent(name))
            }
        }
        expiryStatus.left = DeletionLeftovers()
    }

    /// Bytes used by conversations and their summaries.
    public func totalSizeOnDisk() -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: directoryURL,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]
        ) else {
            return 0
        }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                  values.isRegularFile == true
            else { continue }
            total += Int64(values.fileSize ?? 0)
        }
        return total
    }

    /// A plain-text rendering for sharing or reviewing a session outside
    /// the app (e.g. AirDrop'd as a .txt file). The clock time is computed
    /// by hand from the raw seconds plus a caller-supplied UTC offset
    /// rather than through `DateFormatter`, which is locale-sensitive and
    /// would otherwise make this render differently on a test machine than
    /// on the phone. The app passes the phone's offset at each timestamp;
    /// tests pass 0.
    ///
    /// Opens with the conversation's name, if it has one, and its date:
    /// pasted into a chat or a note, the lines alone never say which day
    /// the doctor said it.
    public static func exportText(_ record: TranscriptSessionRecord, utcOffsetSeconds: Int = 0) -> String {
        exportText(record, utcOffsetAt: { _ in utcOffsetSeconds })
    }

    /// As above, with the offset looked up per timestamp: a summer
    /// conversation shared in winter keeps the clock times it was said at.
    /// With `marksUncertain`, a line the engine was unsure of says so.
    public static func exportText(_ record: TranscriptSessionRecord, utcOffsetAt offset: (TimeInterval) -> Int, marksUncertain: Bool = false, currentLanguageCode: String = "he") -> String {
        let body = exportBody(record, utcOffsetAt: offset, marksUncertain: marksUncertain, currentLanguageCode: currentLanguageCode)
        return record.cutShort ? "\(TranscriptSessionRecord.cutShortNote)\n\n\(body)" : body
    }

    private static func exportBody(_ record: TranscriptSessionRecord, utcOffsetAt offset: (TimeInterval) -> Int, marksUncertain: Bool, currentLanguageCode: String) -> String {
        let formatted = record.segments
            .map { segment in
                let time = record.timeText(of: segment, utcOffsetSeconds: record.utcOffsetSeconds(orPhone: offset, at: segment.startTimestamp))
                let star = segment.isStarred ? "★ " : ""
                // As on the caption screen: pasted into a chat, "050 123
                // 4567" in a Hebrew line would read "4567 123 050".
                let said = CaptionLayout.isolatingNumbers(segment.text)
                // The question mark the screen showed, in words: whoever
                // reads "two pills at ten thirty" in a chat should know too.
                let unsure = marksUncertain && CaptionConfidence.isUncertain(segment, engine: record.engine, model: record.modelVariant)
                let warning = unsure ? tr("ייתכן שלא נשמעה נכון. ", "May not have been heard correctly. ") : ""
                // "Unknown speaker:" on every unrecognised line says nothing;
                // numbered voices ("Speaker 2") still tell turns apart.
                let name = segment.speakerName.flatMap { TranscriptSessionSummary.isUnknownSpeakerLabel($0) ? nil : $0 }
                // A Hebrew name before an English line set the whole line
                // right to left ("?how did you sleep :סבתא"): the line's own
                // direction mark goes first (`SpeakerLine`).
                let parts = SpeakerLine.parts(name, said)
                let line = "\(star)[\(time)] \(warning)\(parts.name)\(parts.text)"
                // Pasted into a chat, a line opening with an English word
                // would be laid out left to right and read out of order.
                return parts.mark.isEmpty ? CaptionLayout.marked(line) : parts.mark + line
            }
        let date = formattedDate(record.startedAt, utcOffsetSeconds: record.utcOffsetSeconds ?? offset(record.startedAt))
        let heading = namedHeading(title: record.title, date: date) ?? tr("שיחה מתאריך %1", "Conversation from %1", args: ["\(date)"])
        guard !formatted.isEmpty else { return heading }
        let transcript = formatted.joined(separator: "\n")
        let numbered = record.segments.count < numbersBlockMinimumLines ? [] : zip(record.segments, formatted)
            .filter { NumberEmphasis.hasListableNumber($0.0.text, languageCode: record.languageCode(of: $0.0, orCurrent: currentLanguageCode)) }
            .prefix(numbersBlockLimit)
            .map(\.1)
        guard !numbered.isEmpty else { return "\(heading)\n\n\(transcript)" }
        return tr(
            "%1\n\nמספרים שנאמרו:\n%2\n\nהשיחה:\n%3", "%1\n\nNumbers mentioned:\n%2\n\nThe conversation:\n%3", args: ["\(heading)", "\(numbered.joined(separator: "\n"))", "\(transcript)"]
        )
    }

    /// Every saved conversation as one text, to keep or move elsewhere:
    /// a heading, then each conversation exactly as its own share text,
    /// oldest first, with a rule between neighbours and none after the
    /// last. `nil` when there is nothing to share.
    public static func exportAllText(_ records: [TranscriptSessionRecord], utcOffsetAt offset: (TimeInterval) -> Int, marksUncertain: Bool, currentLanguageCode: String = "he") -> String? {
        guard !records.isEmpty else { return nil }
        let oldestFirst = records.enumerated()
            .sorted { ($0.element.startedAt, $0.offset) < ($1.element.startedAt, $1.offset) }
            .map(\.element)
        let body = oldestFirst
            .map { exportText($0, utcOffsetAt: offset, marksUncertain: marksUncertain, currentLanguageCode: currentLanguageCode) }
            .joined(separator: "\n\n──────────\n\n")
        return "\(tr("כל השיחות מתוך אוזן", "All conversations from Ozen"))\n\n\(body)"
    }

    /// Every saved conversation as `exportAllText` gives them, but taken
    /// one at a time: each is loaded, handed to `write` and let go before
    /// the next is loaded. Sharing everything used to hold every record,
    /// every text, the joined text and its bytes at once, so a long
    /// history could close the app with nothing said, as Android stopped
    /// doing in 289bcecc. Returns false, having written nothing, when no
    /// conversation could be loaded.
    public static func writeExportAll(
        _ summaries: [TranscriptSessionSummary],
        load: (UUID) -> TranscriptSessionRecord?,
        utcOffsetAt offset: (TimeInterval) -> Int,
        marksUncertain: Bool,
        currentLanguageCode: String = "he",
        write: (String) throws -> Void
    ) rethrows -> Bool {
        try writeExportAllCounting(summaries, load: load, utcOffsetAt: offset, marksUncertain: marksUncertain, currentLanguageCode: currentLanguageCode, write: write).wroteAny
    }

    /// As `writeExportAll`, and says how many conversations could not be
    /// loaded. When some were left out, the text ends with a rule and the
    /// line `exportAllSkippedNotice` gives, so the file of "everything"
    /// never looks complete when it is not.
    static func writeExportAllCounting(
        _ summaries: [TranscriptSessionSummary],
        missingSummaries: Int = 0,
        load: (UUID) -> TranscriptSessionRecord?,
        utcOffsetAt offset: (TimeInterval) -> Int,
        marksUncertain: Bool,
        currentLanguageCode: String = "he",
        write: (String) throws -> Void
    ) rethrows -> ExportAllOutcome {
        let oldestFirst = summaries.enumerated()
            .sorted { ($0.element.startedAt, $0.offset) < ($1.element.startedAt, $1.offset) }
            .map(\.element.id)
        var wroteAny = false
        var skipped = missingSummaries
        for id in oldestFirst {
            guard let record = load(id) else {
                skipped += 1
                continue
            }
            try write(wroteAny ? exportAllRule : "\(tr("כל השיחות מתוך אוזן", "All conversations from Ozen"))\n\n")
            try write(exportText(record, utcOffsetAt: offset, marksUncertain: marksUncertain, currentLanguageCode: currentLanguageCode))
            wroteAny = true
        }
        if wroteAny, let notice = exportAllSkippedNotice(skipped) {
            try write(exportAllRule + notice)
        }
        return ExportAllOutcome(wroteAny: wroteAny, skipped: skipped)
    }

    private static let exportAllRule = "\n\n──────────\n\n"

    /// "2 conversations could not be read", or nil when every
    /// conversation was read. Written at the end of the file of everything
    /// and shown in the app, so what was left out is never a surprise.
    public static func exportAllSkippedNotice(_ count: Int, in language: UILanguage = Localization.language) -> String? {
        guard count > 0 else { return nil }
        if count == 1 { return tr("לא ניתן היה לקרוא שיחה אחת", "1 conversation could not be read", in: language) }
        return tr("לא ניתן היה לקרוא %1 שיחות", "%1 conversations could not be read", args: ["\(count)"], in: language)
    }

    /// The file of every saved conversation at `url`, written one
    /// conversation at a time (see the static `writeExportAll`). Returns
    /// false, leaving no file, when there is nothing to share.
    public func writeExportAll(to url: URL, utcOffsetAt offset: (TimeInterval) -> Int, marksUncertain: Bool, currentLanguageCode: String = "he") throws -> Bool {
        try writeExportAllCounting(to: url, utcOffsetAt: offset, marksUncertain: marksUncertain, currentLanguageCode: currentLanguageCode).wroteAny
    }

    /// As `writeExportAll(to:...)`, and says how many conversations were
    /// left out because they could not be read.
    public func writeExportAllCounting(to url: URL, utcOffsetAt offset: (TimeInterval) -> Int, marksUncertain: Bool, currentLanguageCode: String = "he") throws -> ExportAllOutcome {
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let outcome: ExportAllOutcome
        do {
            let handle = try FileHandle(forWritingTo: url)
            do {
                let listed = listForExport()
                outcome = try Self.writeExportAllCounting(
                    listed.summaries,
                    missingSummaries: listed.unreadable,
                    load: { load(id: $0) },
                    utcOffsetAt: offset,
                    marksUncertain: marksUncertain,
                    currentLanguageCode: currentLanguageCode
                ) {
                    try handle.write(contentsOf: Data($0.utf8))
                }
            } catch {
                try? handle.close()
                throw error
            }
            try handle.close()
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        if !outcome.wroteAny { try? FileManager.default.removeItem(at: url) }
        return outcome
    }

    /// "Conversations from Ozen 2026-11-07.txt": the date is the phone's
    /// own at `now`.
    public static func exportAllFileName(now: TimeInterval, utcOffsetSeconds: Int) -> String {
        let date = CivilDate(daysSinceEpoch: CivilDate.localDay(of: now, utcOffsetSeconds: utcOffsetSeconds))
        let day = "\(date.year)-\(twoDigits(date.month))-\(twoDigits(date.day))"
        return tr("שיחות מתוך אוזן %1", "Conversations from Ozen %1", args: ["\(day)"]) + ".txt"
    }

    /// A long conversation shared as text opens with the lines that had a
    /// time, an amount or a phone number in them (see `NumberEmphasis`), so
    /// whoever reads it in a chat finds what the doctor said without
    /// scrolling through an hour of talk. A short one is read whole anyway.
    static let numbersBlockMinimumLines = 20
    static let numbersBlockLimit = 12

    /// Starred lines as plain text for sharing: one block per
    /// conversation, headed by its date, then each line with its time and
    /// who said it. Dates are computed by hand for the same reason as the
    /// clock times: identical output on the phone and in tests. With
    /// `marksUncertain`, a line the engine was unsure of says so.
    public static func exportStarredText(_ lines: [StarredLine], utcOffsetSeconds: Int = 0) -> String {
        exportStarredText(lines, utcOffsetAt: { _ in utcOffsetSeconds })
    }

    public static func exportStarredText(_ lines: [StarredLine], utcOffsetAt offset: (TimeInterval) -> Int, marksUncertain: Bool = false) -> String {
        var blocks: [String] = []
        var currentSession: UUID?
        var currentDate: String?
        var block: [String] = []
        for line in lines {
            let at = line.fromRecording ? line.sessionStartedAt : line.segment.startTimestamp
            let zone = line.utcOffsetSeconds(at: at) ?? offset(at)
            let date = formattedDate(at, utcOffsetSeconds: zone)
            if line.sessionID != currentSession || date != currentDate {
                if !block.isEmpty { blocks.append(block.joined(separator: "\n")) }
                // Two conversations on one day read apart by their names.
                currentDate = date
                block = [namedHeading(title: line.sessionTitle, date: date) ?? date]
                currentSession = line.sessionID
            }
            let time = line.recordingPosition.map(TranscriptFormats.clock)
                ?? formattedClockTime(at, utcOffsetSeconds: zone)
            let said = CaptionLayout.isolatingNumbers(line.segment.text)
            let warning = marksUncertain && line.isUncertain ? tr("ייתכן שלא נשמעה נכון. ", "May not have been heard correctly. ") : ""
            let name = line.segment.speakerName.flatMap { TranscriptSessionSummary.isGenericLabel($0) ? nil : $0 }
            let parts = SpeakerLine.parts(name, said)
            let text = "[\(time)] \(warning)\(parts.name)\(parts.text)"
            // As in `exportText`: read in order when pasted into a chat.
            block.append(parts.mark.isEmpty ? CaptionLayout.marked(text) : parts.mark + text)
        }
        if !block.isEmpty { blocks.append(block.joined(separator: "\n")) }
        return blocks.joined(separator: "\n\n")
    }

    /// "Name, date" for a named conversation, nil otherwise. Like the lines
    /// under it: "WhatsApp mehabank" pasted into a chat would be laid out
    /// left to right, so a Hebrew name opening with a Latin word gets a
    /// right-to-left mark; an all-English name stays as it is.
    private static func namedHeading(title: String?, date: String) -> String? {
        guard let title, !title.isEmpty else { return nil }
        return CaptionLayout.marked(title) + ", \(date)"
    }

    /// Day.month.year of a timestamp in the given UTC offset.
    private static func formattedDate(_ timestamp: TimeInterval, utcOffsetSeconds: Int) -> String {
        let date = CivilDate(daysSinceEpoch: CivilDate.localDay(of: timestamp, utcOffsetSeconds: utcOffsetSeconds))
        return "\(twoDigits(date.day)).\(twoDigits(date.month)).\(date.year)"
    }

    /// "14:02:07": the clock time of `timestamp` at the given offset from UTC.
    public static func formattedClockTime(_ timestamp: TimeInterval, utcOffsetSeconds: Int) -> String {
        let totalSeconds = SafeWhole.int(timestamp.rounded(.down)) + utcOffsetSeconds
        // Wrap into a single day of seconds so a session that (in theory)
        // started with a huge or negative timestamp still prints a valid
        // 24-hour clock reading instead of garbage.
        let secondsOfDay = ((totalSeconds % 86_400) + 86_400) % 86_400
        let hours = secondsOfDay / 3_600
        let minutes = (secondsOfDay % 3_600) / 60
        let seconds = secondsOfDay % 60
        return "\(twoDigits(hours)):\(twoDigits(minutes)):\(twoDigits(seconds))"
    }

    private static func twoDigits(_ value: Int) -> String {
        value < 10 ? "0\(value)" : "\(value)"
    }

    private static func strippingNiqqud(_ text: String) -> String {
        HebrewText.stripNiqqud(text)
    }

    /// Arabic spelling variants that people type one way and engines write
    /// another: harakat (U+064B...U+065F), the superscript alef (U+0670)
    /// and the stretching tatweel (U+0640) are dropped; hamza and madda
    /// alefs and the wasla alef become a plain alef, a hamza on waw or ya the
    /// plain letter, alef maqsura becomes ya, and ta marbuta becomes ha. Every folded letter is one letter
    /// for one letter, so line numbers and word boundaries are unchanged.
    private static func foldingArabicSpelling(_ text: String) -> String {
        var folded = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x064B...0x065F, 0x0670, 0x0640: continue
            case 0x0623, 0x0625, 0x0622, 0x0671: folded.append("\u{0627}")
            case 0x0624: folded.append("\u{0648}")
            case 0x0626, 0x0649: folded.append("\u{064A}")
            case 0x0629: folded.append("\u{0647}")
            default: folded.append(scalar)
            }
        }
        return String(folded)
    }
}

/// One lock and one edit counter per conversation folder, shared by every
/// store that points at it, so an edit's read-patch-write and the live
/// autosave take turns, and an edit through any store makes every store's
/// autosave memory of that file untrusted.
enum TranscriptStoreLocks {
    private static let guardLock = NSLock()
    nonisolated(unsafe) private static var locks: [String: NSRecursiveLock] = [:]
    nonisolated(unsafe) private static var counters: [String: TranscriptFolderEdits] = [:]

    static func lock(forFolder url: URL) -> NSRecursiveLock {
        let key = url.standardizedFileURL.path
        guardLock.lock()
        defer { guardLock.unlock() }
        if let existing = locks[key] { return existing }
        let made = NSRecursiveLock()
        locks[key] = made
        return made
    }

    static func edits(forFolder url: URL) -> TranscriptFolderEdits {
        let key = url.standardizedFileURL.path
        guardLock.lock()
        defer { guardLock.unlock() }
        if let existing = counters[key] { return existing }
        let made = TranscriptFolderEdits()
        counters[key] = made
        return made
    }
}
