import Foundation

public enum FileTranscriptionProblem: Sendable, Equatable, CaseIterable {
    case couldNotRead
    case noAudio
    case noSpeech
    case needsWiFi
    case offline
    case notEnoughStorage
    case modelFailed
    case modelDownloadFailed
    case unexpected
    case anotherRunning

    public init(_ failure: EngineUnavailability) {
        switch failure.kind {
        case .notEnoughStorage: self = .notEnoughStorage
        case .waitingForWiFi: self = .needsWiFi
        case .modelLoadFailed: self = .modelFailed
        case .modelDownloadFailed: self = .modelDownloadFailed
        case .noInternet: self = .offline
        default: self = .unexpected
        }
    }

    public var message: String {
        switch self {
        case .couldNotRead: return tr("לא הצלחנו לפתוח את הקובץ. ייתכן שהוא פגום או שהסוג שלו לא נתמך.", "This file couldn’t be opened. It may be damaged, or its type isn’t supported.")
        case .noAudio: return tr("בקובץ הזה אין קול להמרה לטקסט.", "This file has no sound to turn into text.")
        case .noSpeech: return tr("לא נמצא דיבור בהקלטה הזו.", "No speech was found in this recording.")
        case .needsWiFi: return tr("הורדת המודל ממתינה ל־Wi‑Fi. אפשר להתחבר ל־Wi‑Fi, או לאשר בהגדרות להוריד גם בחבילת הגלישה.", "The model download is waiting for Wi‑Fi. Connect to Wi‑Fi, or allow downloads over cellular data in Settings.")
        case .offline: return tr("אין חיבור לאינטרנט, ולכן אי אפשר להוריד את המודל.", "There is no internet connection, so the model can’t be downloaded.")
        case .notEnoughStorage: return tr("אין מספיק מקום פנוי בטלפון להורדת המודל.", "There isn’t enough free space on the phone to download the model.")
        case .modelFailed: return tr("המודל לא נטען. אפשר לנסות שוב או לבחור מודל אחר.", "The model didn’t load. Try again, or choose another model.")
        case .modelDownloadFailed: return tr("הורדת המודל נכשלה. כדאי לבדוק את החיבור ולנסות שוב.", "The model download failed. Check the connection and try again.")
        case .unexpected: return tr("משהו השתבש בהמרת ההקלטה לטקסט. אפשר לנסות שוב.", "Something went wrong while turning the recording into text. Try again.")
        case .anotherRunning: return tr("הקובץ האחר עדיין בהמרה לטקסט. כשההמרה תסתיים, אפשר לשתף את הקובץ הזה שוב.", "Ozen is still transcribing the other file. Share this one again when it's done.")
        }
    }
}

public extension FileTranscriptionProblem {
    /// What a file shared while another is being turned into text must be
    /// told: the running one is left alone and no second model is loaded.
    static func forNewShare(isTranscribing: Bool) -> FileTranscriptionProblem? {
        isTranscribing ? .anotherRunning : nil
    }
}

public enum HistorySave: Sendable, Equatable {
    case saved(UUID)
    case off
    case failed

    /// Whether the text is kept anywhere but the screen showing it.
    public var keepsText: Bool {
        if case .saved = self { return true }
        return false
    }

    public var message: String {
        switch self {
        case .saved: return tr("נשמר בהיסטוריה, ואפשר לחפש אותו שם.", "Saved to History, where you can search it.")
        case .off: return tr("שמירת שיחות כבויה, ולכן ההקלטה לא נשמרה בהיסטוריה. כדאי לשתף את הטקסט לפני שסוגרים את המסך.", "History saving is off, so this wasn’t saved to History. Share the text before you close this screen.")
        case .failed: return tr("השמירה בהיסטוריה נכשלה. ייתכן שהטלפון מלא. כדאי לשתף את הטקסט לפני שסוגרים את המסך.", "Couldn’t save to History. The phone may be full. Share the text before you close this screen.")
        }
    }
}

public enum FileTranscription: Sendable, Equatable {
    case idle
    case ready(Ready)
    case working(Working)
    case done(Done)
    case failed(name: String, problem: FileTranscriptionProblem)

    /// Finished text that History doesn't hold (saving off, or the save
    /// failed) lives only on the screen showing it: one tap on Close, the
    /// back swipe or a swipe down threw it away after a long wait, so
    /// leaving asks first.
    public var leavingLosesText: Bool {
        if case .done(let done) = self { return !done.history.keepsText }
        return false
    }

    /// Closing the screen now would throw work away: a run under way, or
    /// text saved nowhere else.
    public var keepsItsScreen: Bool {
        if case .working = self { return true }
        return leavingLosesText
    }

    public struct Ready: Sendable, Equatable {
        public var name: String
        public var language: UILanguage
        public var model: WhisperModelOption?
        public var installed: [WhisperModelOption]
        public var toDownload: WhisperModelOption
        public var durationSeconds: Double?
        public var captionsRunning: Bool
        public var interruption: String?

        public init(name: String, language: UILanguage, model: WhisperModelOption?, installed: [WhisperModelOption], toDownload: WhisperModelOption, durationSeconds: Double?, captionsRunning: Bool) {
            self.name = name
            self.language = language
            self.model = model
            self.installed = installed
            self.toDownload = toDownload
            self.durationSeconds = durationSeconds
            self.captionsRunning = captionsRunning
        }
    }

    public struct Working: Sendable, Equatable {
        public enum Stage: Sendable, Equatable {
            case downloading
            case loading
            case transcribing
        }

        public var name: String
        public var language: UILanguage
        public var model: WhisperModelOption
        public var stage: Stage
        public var fraction: Double?
        public var timeLeftSeconds: Double?
        public var lines: [TranscribedLine]

        public init(name: String, language: UILanguage, model: WhisperModelOption, stage: Stage, fraction: Double? = nil, timeLeftSeconds: Double? = nil, lines: [TranscribedLine] = []) {
            self.name = name
            self.language = language
            self.model = model
            self.stage = stage
            self.fraction = fraction
            self.timeLeftSeconds = timeLeftSeconds
            self.lines = lines
        }
    }

    public struct Done: Sendable, Equatable {
        public var name: String
        public var language: UILanguage
        public var model: WhisperModelOption
        public var lines: [TranscribedLine]
        public var history: HistorySave
        public var endMissing: Bool
        public var backgroundExpired: Bool
        /// Set when the run broke off partway: the lines made so far are
        /// here, and this is what went wrong.
        public var stoppedBy: FileTranscriptionProblem?

        public init(name: String, language: UILanguage, model: WhisperModelOption, lines: [TranscribedLine], history: HistorySave, endMissing: Bool = false, stoppedBy: FileTranscriptionProblem? = nil, backgroundExpired: Bool = false) {
            self.name = name
            self.language = language
            self.model = model
            self.lines = lines
            self.history = history
            self.endMissing = endMissing
            self.backgroundExpired = backgroundExpired
            self.stoppedBy = stoppedBy
        }

        public var recordID: UUID? {
            if case .saved(let id) = history { return id }
            return nil
        }
    }
}

extension FileTranscription.Working.Stage {
    public var title: String {
        switch self {
        case .downloading: return tr("מורידים את המודל", "Downloading the model")
        case .loading: return tr("מכינים את המודל", "Getting the model ready")
        case .transcribing: return tr("ממירים את ההקלטה לטקסט", "Turning the recording into text")
        }
    }
}

extension FileTranscription.Done {
    public static var partialTitle: String {
        tr("רק חלק מההקלטה הומר לטקסט.", "Only part of the recording was turned into text.")
    }

    public static var stoppedPartwayMessage: String {
        tr("ההמרה לטקסט נעצרה באמצע, ולכן הטקסט נקטע לפני הסוף.", "Turning the recording into text stopped partway, so the text ends early.")
    }

    public static var backgroundMessage: String {
        tr("הטלפון עצר את התמלול ברקע. אפשר לנסות שוב ולהשאיר את אוזן פתוחה.", "The phone stopped transcription in the background. Try again with Ozen open.")
    }

    public var endNotice: String? {
        if backgroundExpired { return Self.backgroundMessage }
        return endMissing ? Self.endMissingMessage : nil
    }

    public static var endMissingMessage: String {
        tr("לא היה אפשר לקרוא את סוף ההקלטה, ולכן הטקסט נקטע לפני הסוף.", "The end of this recording couldn’t be read, so the text stops early.")
    }
}

extension FileTranscription {
    /// What VoiceOver hears when the screen moves from `previous` to this
    /// state: a new stage, the result or the problem. The whole screen is
    /// replaced each time, so without this a blind reader heard nothing
    /// start, finish or fail. Progress within one stage stays quiet.
    public func announcement(after previous: FileTranscription) -> String? {
        switch (self, previous) {
        case let (.working(now), .working(before)) where now.stage == before.stage:
            return nil
        case let (.working(now), _):
            return now.stage.title
        case (.done, .done):
            return nil
        case let (.done(done), _):
            if let problem = done.stoppedBy {
                let details = [done.history.message, Done.stoppedPartwayMessage, problem.message].joined(separator: " ")
                return Done.partialTitle + " " + details
            }
            if done.backgroundExpired {
                return [Done.partialTitle, done.history.message, Done.backgroundMessage].joined(separator: " ")
            }
            let details = ([done.history.message] + (done.endMissing ? [Done.endMissingMessage] : [])).joined(separator: " ")
            return tr("ההקלטה הומרה לטקסט. %1", "Recording turned into text. %1", args: ["\(details)"])
        case let (.failed(_, problem), .failed(_, before)) where problem == before:
            return nil
        case let (.failed(_, problem), _):
            return problem.message
        case let (.ready(ready), .working):
            return ready.interruption
        case (.idle, _), (.ready, _):
            return nil
        }
    }
}
