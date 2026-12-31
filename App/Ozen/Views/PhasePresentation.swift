import SwiftUI
import OzenKit

/// Turns the pipeline's structured state into what the caption bar
/// shows: a short Hebrew title, an optional second line saying what to do
/// about it, an icon, a colour, and a progress value when one exists. The
/// pipeline itself never produces user-facing text — every string lives
/// here, in one place, so the whole app's status vocabulary can be read
/// (and translated) top to bottom.
struct PhasePresentation {
    enum Action {
        case none
        case start
        case pause
        case resume
        /// Cut the phone off mid-phrase; captions then come back by themselves.
        case stopSpeaking
        case retry
        case retrySounds
        case openSystemSettings
        case openEngineSettings
        /// Settings, opened where the phone's own backup model is offered.
        case openBackupSettings
        /// Ask before downloading the model over cellular data.
        case confirmCellularDownload
    }

    let title: String
    let detail: String?

    /// About what two lines beside the round button hold at large text. A
    /// longer detail was cut off with "…", losing exactly its last part
    /// ("ask whoever set up the phone"), so it takes the bar's full width.
    static let statusDetailCapacity = 36

    var detailFitsInStatus: Bool {
        (detail?.count ?? 0) <= Self.statusDetailCapacity
    }
    let systemImage: String
    let tint: Color
    let progress: Double?
    let isBusy: Bool
    let action: Action

    /// The round button's name for VoiceOver when a tap starts, pauses or
    /// continues the captions: the button says what it does, and the state
    /// ("Listening", "Paused") is its value. Nil where a tap retries or
    /// opens a setting; the title is then its name.
    var actionLabel: String? {
        switch action {
        case .pause: tr("השהיית כתוביות", "Pause captions")
        case .resume: tr("המשך כתוביות", "Continue captions")
        case .start: tr("התחלת כתוביות", "Start captions")
        case .stopSpeaking: tr("עצירת הדיבור", "Stop speaking")
        case .retrySounds: tr("נסו שוב", "Try again")
        default: nil
        }
    }

    /// Pause and Continue differ by shape, not only by colour or words.
    var actionImage: String {
        switch action {
        case .pause: "pause.fill"
        case .resume, .start: "play.fill"
        case .stopSpeaking: "stop.fill"
        default: systemImage
        }
    }

    /// What the round button in the bar shows. Its words stand in the line
    /// above it, so each state has a sign of its own: the sound level while
    /// captions listen, a spinner while something starts, and what a tap
    /// does or what is wrong everywhere else.
    enum RoundSign: Equatable {
        case level
        case spinner
        case symbol(String)
    }

    var roundSign: RoundSign {
        if action == .none {
            if isBusy { return progress == nil ? .spinner : .symbol("arrow.down") }
            return systemImage == "waveform" ? .level : .symbol("pause.fill")
        }
        switch action {
        case .pause: return .level
        case .retrySounds: return .symbol("arrow.clockwise")
        default: return .symbol(actionImage)
        }
    }

    enum RoundTone: CaseIterable {
        case accent, plain, quiet, warning, fault
    }

    var roundTone: RoundTone {
        switch action {
        case .none: .quiet
        case .pause: .accent
        case .start, .resume, .stopSpeaking: .plain
        default: tint == .red ? .fault : .warning
        }
    }

    /// What stands before the state's words: a dot for listening, paused and
    /// off; the reason's own symbol where the round button can't show it (a
    /// call, the phone talking, sounds only); a spinner while Ozen tries
    /// again by itself.
    enum LineMark: Equatable {
        case none
        case dot
        case spinner
        case symbol(String)
    }

    var lineMark: LineMark {
        if isBusy { return action == .none ? .none : .spinner }
        if ["waveform", "pause.circle.fill", "play.circle.fill"].contains(systemImage) { return .dot }
        return roundSign == .symbol(systemImage) ? .none : .symbol(systemImage)
    }

    /// The line under the state's words. The round button has no words of
    /// its own, so what a tap does is said here, in every state that has
    /// something to press. Not every reason ends with it by itself.
    var lineDetail: String? {
        switch action {
        case .pause: return [stateDetail, tr("הקישו כדי להשהות", "Tap to pause")].compactMap { $0 }.joined(separator: " · ")
        case .retrySounds: return [detail, tr("הקישו כדי לנסות שוב", "Tap to try again")].compactMap { $0 }.joined(separator: " · ")
        default: return detail
        }
    }

    /// The detail without the tap hint, for VoiceOver: the button's own
    /// label says what a tap does.
    var stateDetail: String? {
        guard let detail, actionLabel != nil else { return detail }
        if action == .stopSpeaking, let separator = detail.range(of: " · ") {
            return String(detail[..<separator.lowerBound])
        }
        let hints = [
            tr("הקישו כדי להשהות", "Tap to pause"),
            tr("הקישו כדי להמשיך", "Tap to continue"),
            tr("הקישו כדי להתחיל", "Tap to start"),
            tr("הקישו כדי להחזיר כתוביות", "Tap to bring captions back"),
        ]
        if hints.contains(detail) { return nil }
        for hint in hints where detail.hasSuffix(" · " + hint) {
            return String(detail.dropLast(hint.count + 3))
        }
        return detail
    }

    init(
        phase: PipelinePhase,
        engine: TranscriptionEngineKind?,
        interruptedBySystem: Bool,
        scheduledRetry: ScheduledRetry? = nil,
        downloadSecondsRemaining: Double? = nil,
        pausedForSpeech: Bool = false,
        coveringForCloud: Bool = false,
        coveredEngine: TranscriptionEngineKind? = nil,
        coverReason: EngineUnavailability.Kind? = nil,
        coverDetail: String? = nil,
        offerBackup: Bool = false,
        spokenLanguage: UILanguage = .hebrew,
        network: NetworkConditions? = nil,
        soundsOnly: Bool = false,
        soundsOnlyRequested: Bool = false,
        builtInOffered: Bool = false,
        modelGettingReady: Bool = false,
        starterCover: Bool = false,
        modelJustReady: Bool = false,
        pausedForRecording: Bool = false,
        soundAlertsPaused: Bool = false
    ) {
        // A night chosen during a call can still have the old listening
        // phase. The choice survives a lost microphone, too. Only actual
        // capture earns the green listening state below.
        if soundsOnlyRequested, !soundsOnly, !pausedForSpeech, !pausedForRecording,
           phase == .idle || phase == .paused || phase.isListening {
            self.init(
                title: interruptedBySystem
                    ? tr("ההתראות על צלילים מושהות בגלל שיחה או אפליקציה אחרת", "Sound alerts paused for a call or another app")
                    : tr("ההתראות על צלילים מופעלות מחדש", "Sound alerts are starting again"),
                detail: interruptedBySystem
                    ? tr("הן ימשיכו לבד כשהמיקרופון יתפנה", "They’ll continue on their own once the microphone is free")
                    : nil,
                systemImage: interruptedBySystem ? "phone.fill" : "arrow.clockwise",
                tint: .orange,
                action: .retrySounds
            )
            return
        }

        // Only captions the call interrupted come back when it ends: ones
        // she paused or stopped herself stay that way, and saying they
        // would continue on their own was false. So was it over a failure
        // nothing retries (no key, no microphone permission): the call
        // ending doesn't bring those back, and their own screen says what
        // to do.
        let failedForGood: Bool
        if case .failed = phase { failedForGood = scheduledRetry == nil } else { failedForGood = false }
        if interruptedBySystem, phase != .idle, phase != .paused || pausedForSpeech, !failedForGood {
            // iOS doesn't promise to say when a call ends, and can simply
            // never send it: without a tap she'd be stuck on this screen
            // for good. A tap tries to take the microphone back right now;
            // if the call is actually still going, iOS just refuses again
            // and she stays safely paused.
            self.init(
                title: tr("הכתוביות מושהות בגלל שיחה או אפליקציה אחרת", "Captions paused for a call or another app"),
                detail: tr("הכתוביות ימשיכו לבד כשהמיקרופון יתפנה · הקישו כדי לנסות עכשיו", "They’ll continue on their own once the microphone is free · Tap to try now"),
                systemImage: "phone.fill",
                tint: .orange,
                action: .resume
            )
            return
        }

        if pausedForRecording, !interruptedBySystem, !pausedForSpeech, phase == .paused || phase == .idle {
            // Said as on Android: captions stopped because a recording is
            // being turned into text, and come back by themselves. A tap
            // does nothing: resuming would load the live speech model beside
            // the transcription's, which can run the phone out of memory.
            self.init(
                title: soundAlertsPaused
                    ? tr("הכתוביות והתראות הצליל מושהות בזמן שהקלטה הופכת לטקסט", "Captions and sound alerts are paused while a recording is turned into text")
                    : tr("הכתוביות מושהות בזמן שהקלטה הופכת לטקסט", "Captions are paused while a recording is turned into text"),
                detail: tr("הן יחזרו לבד כשהיא תסתיים", "They come back when it’s done"),
                systemImage: "pause.circle.fill",
                tint: .orange,
                action: .none
            )
            return
        }

        if soundsOnly, !interruptedBySystem, phase == .idle || phase == .paused, !pausedForSpeech {
            self.init(
                title: tr("מאזינה לצלילים בלבד", "Listening for sounds only"),
                detail: tr("הקישו כדי להחזיר כתוביות", "Tap to bring captions back"),
                systemImage: "ear.badge.waveform",
                tint: .green,
                action: phase == .idle ? .start : .resume
            )
            return
        }

        switch phase {
        case .idle:
            self.init(title: tr("הכתוביות כבויות", "Captions are off"), detail: tr("הקישו כדי להתחיל", "Tap to start"), systemImage: "play.circle.fill", tint: .secondary, action: .start)

        case .requestingMicrophonePermission:
            self.init(title: tr("מבקשים גישה למיקרופון", "Asking for microphone access"), detail: tr("אשרו בחלון שנפתח", "Allow it in the window that opens"), systemImage: "mic.badge.plus", tint: .yellow, isBusy: true)

        case .preparingEngine(let progress):
            self.init(preparation: progress, engine: engine, secondsRemaining: downloadSecondsRemaining)

        case .startingAudio:
            self.init(title: tr("מפעילים את המיקרופון", "Starting the microphone"), detail: nil, systemImage: "mic", tint: .yellow, isBusy: true)

        case .listening where coveringForCloud && coveredEngine == .homeServer && coverReason == .homeServerRejected:
            self.init(title: tr("מאזינה", "Listening"), detail: HomeServer.rejectedCoverDetail(detail: coverDetail), systemImage: "waveform", tint: .green, action: .pause)

        case .listening where coveringForCloud && coveredEngine == .homeServer && coverReason == .homeServerUnreachable && HomeServer.addressCoverDetail(detail: coverDetail) != nil:
            self.init(title: tr("מאזינה", "Listening"), detail: HomeServer.addressCoverDetail(detail: coverDetail), systemImage: "waveform", tint: .green, action: .pause)

        case .listening where coveringForCloud && coveredEngine == .homeServer && coverReason == .homeServerUnreachable && HomeServer.languageCoverDetail(detail: coverDetail, language: spokenLanguage) != nil:
            self.init(title: tr("מאזינה", "Listening"), detail: HomeServer.languageCoverDetail(detail: coverDetail, language: spokenLanguage), systemImage: "waveform", tint: .green, action: .pause)

        case .listening where coveringForCloud && coveredEngine == .homeServer:
            self.init(title: tr("מאזינה", "Listening"), detail: tr("אין חיבור למחשב בבית, ממשיכים בזיהוי שבטלפון · הקישו כדי להשהות", "Can’t reach the home computer, so the phone carries on by itself · Tap to pause"), systemImage: "waveform", tint: .green, action: .pause)

        // Cloud problems only a person can fix (no key, no credit) get their
        // own detail; a generic "unavailable" here would leave the family
        // with no clue what to actually go fix. While the phone covers, the
        // button still pauses: it used to open Settings in these four
        // cases, which can last days until someone fixes them, and nothing
        // else on the caption screen pauses, so she couldn't turn captions
        // off for a private moment. Settings is one tap away on its button.
        case .listening where coveringForCloud && coveredEngine == .cloud && coverReason == .cloudKeyNeeded && coverDetail == CloudSpeechError.keyRejectedDetail:
            self.init(title: tr("מאזינה", "Listening"), detail: CloudKeyCheck.rejected.message + " · " + tr("הקישו כדי להשהות", "Tap to pause"), systemImage: "waveform", tint: .green, action: .pause)

        case .listening where coveringForCloud && coveredEngine == .cloud && coverReason == .cloudKeyNeeded:
            self.init(title: tr("מאזינה", "Listening"), detail: tr("התמלול בענן לא מוגדר, ממשיכים בזיהוי שבטלפון · בקשו עזרה ממי שהגדיר את הטלפון", "Cloud transcription isn’t set up, so the phone carries on by itself · Ask whoever set up the phone for help") + " · " + tr("הקישו כדי להשהות", "Tap to pause"), systemImage: "waveform", tint: .green, action: .pause)

        case .listening where coveringForCloud && coveredEngine == .cloud && coverReason == .cloudOutOfCredit:
            self.init(title: tr("מאזינה", "Listening"), detail: tr("נגמר הקרדיט לתמלול בענן, ממשיכים בזיהוי שבטלפון · בקשו עזרה ממי שהגדיר את הטלפון", "Cloud transcription’s budget ran out, so the phone carries on by itself · Ask whoever set up the phone for help") + " · " + tr("הקישו כדי להשהות", "Tap to pause"), systemImage: "waveform", tint: .green, action: .pause)

        case .listening where coveringForCloud && coveredEngine == .cloud && coverReason == .cloudLanguageNotCovered:
            self.init(title: tr("מאזינה", "Listening"), detail: tr("השירות הזה לא מתמלל את השפה הזו, ממשיכים בזיהוי שבטלפון · בחרו שירות אחר בהגדרות", "This service can’t caption this language, so the phone carries on by itself · Choose another service in Settings") + " · " + tr("הקישו כדי להשהות", "Tap to pause"), systemImage: "waveform", tint: .green, action: .pause)

        // The phone's built-in recognition writes the captions until the
        // chosen model, still to download, is ready (see `BuiltInWhileWaiting`).
        case .listening where coveringForCloud && coverReason == .waitingForWiFi:
            let detail: String
            switch (starterCover, modelGettingReady) {
            case (true, true):
                detail = tr("עם מודל התחלה קטן, בזמן שהמודל שבחרתם בהכנה · הקישו כדי להשהות", "With a small starter model while the model you chose gets ready · Tap to pause")
            case (true, false):
                detail = tr("עם מודל התחלה קטן, עד שהמודל שבחרתם יירד ב־Wi‑Fi · הקישו כדי להשהות", "With a small starter model until the model you chose downloads over Wi‑Fi · Tap to pause")
            case (false, true):
                detail = tr("בזיהוי הדיבור המובנה בטלפון, בזמן שהמודל בהכנה · הקישו כדי להשהות", "With the phone’s built-in recognition while the model gets ready · Tap to pause")
            case (false, false):
                detail = tr("בזיהוי הדיבור המובנה בטלפון, עד שהמודל יירד ב־Wi‑Fi · הקישו כדי להשהות", "With the phone’s built-in recognition until the model downloads over Wi‑Fi · Tap to pause")
            }
            self.init(title: tr("מאזינה", "Listening"), detail: detail, systemImage: "waveform", tint: .green, action: .pause)

        case .listening where coveringForCloud && engine == .homeServer && coveredEngine == .cloud:
            self.init(title: tr("מאזינה", "Listening"), detail: tr("אין חיבור לענן, ממשיכים עם המחשב בבית · הקישו כדי להשהות", "Can’t reach the cloud, so the home computer carries on · Tap to pause"), systemImage: "waveform", tint: .green, action: .pause)

        case .listening where coveringForCloud:
            // Still captioning, so still green: the words keep coming, only
            // from the phone's own model while the cloud can't be used.
            self.init(title: tr("מאזינה", "Listening"), detail: tr("התמלול בענן לא זמין, ממשיכים בזיהוי שבטלפון · הקישו כדי להשהות", "Cloud captions aren’t available, so the phone carries on by itself · Tap to pause"), systemImage: "waveform", tint: .green, action: .pause)

        case .listening where modelJustReady:
            self.init(title: tr("מאזינה", "Listening"), detail: tr("המודל מוכן, הכתוביות ממשיכות איתו", "The model is ready, captions continue with it") + " · " + tr("הקישו כדי להשהות", "Tap to pause"), systemImage: "waveform", tint: .green, action: .pause)

        case .listening where MobileDataNote.shows(engine: engine, coveringForCloud: coveringForCloud, network: network):
            self.init(title: tr("מאזינה", "Listening"), detail: tr("דרך חבילת הגלישה · הקישו כדי להשהות", "Over cellular data · Tap to pause"), systemImage: "waveform", tint: .green, action: .pause)

        case .listening:
            self.init(title: tr("מאזינה", "Listening"), detail: tr("הקישו כדי להשהות", "Tap to pause"), systemImage: "waveform", tint: .green, action: .pause)

        case .paused where pausedForSpeech:
            // Not "paused": that reads as something to fix, and tapping it
            // would open the microphone onto the phone's own voice.
            self.init(title: tr("הטלפון מדבר", "The phone is talking"), detail: tr("הכתוביות ימשיכו לבד כשהטלפון יסיים לדבר · הקישו כדי לעצור אותו", "Captions will continue on their own when it finishes · Tap to stop it"), systemImage: "speaker.wave.2.fill", tint: .orange, action: .stopSpeaking)

        case .paused:
            self.init(title: tr("מושהה", "Paused"), detail: tr("הקישו כדי להמשיך", "Tap to continue"), systemImage: "pause.circle.fill", tint: .orange, action: .resume)

        case .failed(let failure):
            self.init(failure: failure, engine: engine, spokenLanguage: spokenLanguage)
            if scheduledRetry != nil, failure.silentInput == nil, !HomeServer.missingAddress(failure.engineUnavailability) {
                // The pipeline is already on it. Say so, calmly, and keep
                // the tap as "try right now" rather than the only way out.
                self = PhasePresentation(
                    title: title,
                    detail: tr("מנסים שוב אוטומטית · הקישו כדי לנסות עכשיו", "Trying again on its own · Tap to try now"),
                    systemImage: "arrow.clockwise",
                    tint: .orange,
                    isBusy: true,
                    action: .retry
                )
            }
            // Apple's recognizer can caption right away while the model
            // waits: the tap still opens the cellular question, which then
            // offers it first.
            if builtInOffered, let why = failure.engineUnavailability, why.kind == .waitingForWiFi {
                let size = why.downloadMegabytes.flatMap { $0 > 0 ? ByteSize.megabytes($0) : nil }
                self = PhasePresentation(
                    title: title,
                    detail: [size, tr("יורד לבד כשיהיה Wi‑Fi · הקישו לכתוביות כבר עכשיו", "Downloads on its own once there’s Wi‑Fi · Tap for captions right now")].compactMap { $0 }.joined(separator: " · "),
                    systemImage: systemImage,
                    tint: tint,
                    action: .confirmCellularDownload
                )
            }
            if offerBackup, failure.engineUnavailability?.kind == .homeServerUnreachable,
               !HomeServer.refusedPlainAddress(failure.engineUnavailability),
               !HomeServer.missingAddress(failure.engineUnavailability) {
                // Without the phone's own model nothing can cover for the
                // computer, so the way out is a backup, not another retry.
                self = PhasePresentation(
                    title: title,
                    detail: scheduledRetry != nil
                        ? tr("מנסים שוב אוטומטית · הקישו כדי להוסיף גיבוי בטלפון", "Trying again on its own · Tap to add a backup on the phone")
                        : HomeServer.answeredWrongly(failure.engineUnavailability) || HomeServer.languageNotCovered(failure.engineUnavailability)
                            ? tr("הקישו כדי להוסיף גיבוי בטלפון", "Tap to add a backup on the phone")
                            : HomeServer.unreachableBackupDetail(localNetworkHint: true),
                    systemImage: systemImage,
                    tint: .orange,
                    isBusy: scheduledRetry != nil,
                    action: .openBackupSettings
                )
            }
        }
    }

    private init(
        title: String,
        detail: String?,
        systemImage: String,
        tint: Color,
        progress: Double? = nil,
        isBusy: Bool = false,
        action: Action = .none
    ) {
        self.title = title
        self.detail = detail
        self.systemImage = systemImage
        self.tint = tint
        self.progress = progress
        self.isBusy = isBusy
        self.action = action
    }

    private init(preparation: EnginePreparationProgress, engine: TranscriptionEngineKind?, secondsRemaining: Double?) {
        let modelName = preparation.detail.flatMap { WhisperModelCatalog.option(for: $0)?.displayName } ?? preparation.detail
        switch preparation.stage {
        case .checkingSupport:
            self.init(title: tr("בודקים את מנוע התמלול", "Checking the transcription engine"), detail: nil, systemImage: "gearshape.2", tint: .yellow, isBusy: true)
        case .requestingPermission:
            self.init(title: tr("מבקשים אישור לזיהוי דיבור", "Asking for speech recognition permission"), detail: tr("אשרו בחלון שנפתח", "Allow it in the window that opens"), systemImage: "waveform.badge.plus", tint: .yellow, isBusy: true)
        case .downloadingModel:
            let percent = preparation.fraction.map { Int(($0 * 100).rounded()) }
            let title = percent.map { tr("מורידים את מודל הדיבור · %1%", "Downloading the language model · %1%", args: ["\($0)"]) } ?? tr("מורידים את מודל הדיבור", "Downloading the language model")
            // The download only runs while the app is open; the screen is
            // kept on meanwhile, but she might still switch away.
            let detail = [secondsRemaining.map(Self.remainingText), modelName, tr("פעם אחת בלבד", "Just this once"), tr("השאירו את האפליקציה פתוחה", "Leave the app open")]
                .compactMap { $0 }
                .joined(separator: " · ")
            self.init(title: title, detail: detail, systemImage: "arrow.down.circle", tint: .yellow, progress: preparation.fraction, isBusy: true)
        case .checkingModel:
            let detail = [modelName, tr("השאירו את האפליקציה פתוחה", "Leave the app open")].compactMap { $0 }.joined(separator: " · ")
            self.init(title: tr("בודקים את הקובץ…", "Checking the file…"), detail: detail, systemImage: "gearshape.2", tint: .yellow, isBusy: true)
        case .loadingModel where preparation.isFirstTime:
            self.init(title: tr("מתאימים את המודל לטלפון הזה", "Setting the model up for this phone"), detail: tr("זה עשוי לקחת כמה דקות", "It can take a few minutes") + " · " + tr("השאירו את האפליקציה פתוחה", "Leave the app open"), systemImage: "cpu", tint: .yellow, isBusy: true)
        case .loadingModel where preparation.isTakingLong:
            let detail = tr("זה עשוי לקחת כמה דקות", "It can take a few minutes") + " · " + tr("השאירו את האפליקציה פתוחה", "Leave the app open")
            self.init(title: tr("המודל עדיין נטען", "Still loading the model"), detail: detail, systemImage: "cpu", tint: .yellow, isBusy: true)
        case .loadingModel:
            self.init(title: tr("טוענים את המודל", "Loading the model"), detail: tr("רק רגע", "Just a moment"), systemImage: "cpu", tint: .yellow, isBusy: true)
        case .warmingUp:
            self.init(title: tr("כמעט מוכנים", "Almost ready"), detail: nil, systemImage: "flame", tint: .yellow, isBusy: true)
        }
    }

    private init(failure: PipelineFailure, engine: TranscriptionEngineKind?, spokenLanguage: UILanguage) {
        switch failure.kind {
        case .microphonePermissionDenied:
            self.init(
                title: tr("אין גישה למיקרופון", "No microphone access"),
                detail: tr("הקישו כדי לפתוח את הגדרות המכשיר ולאשר גישה", "Tap to open device settings and allow it"),
                systemImage: "mic.slash",
                tint: .red,
                action: .openSystemSettings
            )

        case .audioSessionFailed where failure.silentInput != nil:
            self.init(
                title: CaptionProblemText.microphoneSilent,
                detail: tr("בדקו את מתג ההשתקה, ואז הקישו כדי לנסות שוב או בחרו מיקרופון אחר למטה", "Check the mute switch, then tap to retry or choose another microphone below"),
                systemImage: "mic.slash", tint: .red, action: .retry
            )

        case .audioSessionFailed:
            self.init(title: CaptionProblemText.microphoneNotResponding(inputName: failure.inputName), detail: tr("הקישו כדי לנסות שוב", "Tap to try again"), systemImage: "exclamationmark.triangle", tint: .red, action: .retry)

        case .noAudioInputs:
            self.init(title: tr("לא נמצא מיקרופון", "No microphone found"), detail: tr("הקישו כדי לנסות שוב", "Tap to try again"), systemImage: "mic.slash", tint: .red, action: .retry)

        case .transcriptionStopped:
            self.init(title: CaptionProblemText.transcriptionStopped, detail: tr("הקישו כדי להמשיך", "Tap to continue"), systemImage: "exclamationmark.triangle", tint: .orange, action: .retry)

        case .engineUnavailable:
            self.init(engineFailure: failure.engineUnavailability, engine: engine, spokenLanguage: spokenLanguage)
        }
    }

    private init(engineFailure: EngineUnavailability?, engine: TranscriptionEngineKind?, spokenLanguage: UILanguage) {
        switch engineFailure?.kind {
        case .speechRecognitionRestricted:
            self.init(
                title: CaptionProblemText.speechRecognitionBlocked,
                detail: [CaptionProblemText.whoCanAllowSpeechRecognition, tr("הקישו כדי לנסות שוב", "Tap to try again")].joined(separator: " · "),
                systemImage: "waveform.slash",
                tint: .red,
                action: .retry
            )
        case .permissionDenied:
            self.init(
                title: tr("אין אישור לזיהוי דיבור", "No speech recognition permission"),
                detail: tr("הקישו כדי לפתוח את הגדרות המכשיר ולאשר גישה", "Tap to open device settings and allow it"),
                systemImage: "waveform.slash",
                tint: .red,
                action: .openSystemSettings
            )
        case .languageNotSupportedOnDevice:
            self.init(
                title: CaptionProblemText.languageNotAvailable(engine: engine, language: spokenLanguage),
                detail: tr("הקישו כדי לעבור למנוע אחר בהגדרות", "Tap to switch engines in Settings"),
                systemImage: "globe",
                tint: .red,
                action: .openEngineSettings
            )
        case .modelDownloadFailed:
            self.init(
                title: CaptionProblemText.modelDownloadFailed(modelWasRemoved: engineFailure?.modelWasRemoved == true),
                detail: tr("בדקו את החיבור לאינטרנט והקישו כדי לנסות שוב", "Check the internet connection and tap to try again"),
                systemImage: "wifi.exclamationmark",
                tint: .red,
                action: .retry
            )
        case .waitingForWiFi:
            let size = engineFailure?.downloadMegabytes.flatMap { $0 > 0 ? ByteSize.megabytes($0) : nil }
            self.init(
                title: engineFailure?.modelWasRemoved == true ? Self.damagedModelRemoved : tr("ממתינים ל־Wi‑Fi כדי להוריד את מודל הדיבור", "Waiting for Wi‑Fi to download the language model"),
                detail: [size, tr("יורד לבד כשיהיה Wi‑Fi · הקישו כדי להוריד עכשיו", "Downloads on its own once there’s Wi‑Fi · Tap to download now")].compactMap { $0 }.joined(separator: " · "),
                systemImage: "wifi",
                tint: .orange,
                action: .confirmCellularDownload
            )
        case .notEnoughStorage:
            let missing = engineFailure?.missingMegabytes.flatMap { $0 > 0 ? tr("צריך לפנות עוד %1", "Need to free up %1 more", args: ["\(Self.sizeText(megabytes: $0))"]) : nil }
            self.init(
                title: tr("אין מספיק מקום פנוי בטלפון", "Not enough free space on the phone"),
                detail: [missing, tr("או הקישו כדי לבחור מודל קטן יותר", "Or tap to choose a smaller model")].compactMap { $0 }.joined(separator: " · "),
                systemImage: "externaldrive.badge.exclamationmark",
                tint: .red,
                action: .openEngineSettings
            )
        case .modelLoadFailed:
            self.init(
                title: CaptionProblemText.modelLoadFailed,
                detail: tr("הקישו כדי לנסות שוב, או בחרו מודל קטן יותר בהגדרות", "Tap to try again, or choose a smaller model in Settings"),
                systemImage: "cpu",
                tint: .red,
                action: .retry
            )
        case .cloudKeyNeeded where engineFailure?.cloudKeyWasRejected == true:
            self.init(
                title: CloudKeyCheck.rejected.message,
                detail: tr("בקשו ממי שהגדיר את הטלפון לתקן את זה · הקישו כדי לפתוח את ההגדרות", "Ask whoever set up the phone to fix it · Tap for Settings"),
                systemImage: "key",
                tint: .orange,
                action: .openEngineSettings
            )
        case .cloudKeyNeeded:
            self.init(
                title: tr("התמלול בענן לא מוגדר", "Cloud transcription isn’t set up"),
                detail: tr("בקשו ממי שהגדיר את הטלפון לתקן את זה · הקישו כדי לפתוח את ההגדרות", "Ask whoever set up the phone to fix it · Tap for Settings"),
                systemImage: "key",
                tint: .orange,
                action: .openEngineSettings
            )
        case .cloudLanguageNotCovered:
            self.init(
                title: tr("השירות לא מתמלל את השפה הזו", "This service can’t caption this language"),
                detail: tr("בחרו שירות אחר · הקישו כדי לפתוח את ההגדרות", "Choose another service · Tap for Settings"),
                systemImage: "globe",
                tint: .orange,
                action: .openEngineSettings
            )
        case .cloudOutOfCredit:
            self.init(
                title: tr("נגמר הקרדיט לתמלול בענן", "Cloud transcription’s budget ran out"),
                detail: tr("בקשו ממי שהגדיר את הטלפון להוסיף קרדיט · הקישו כדי לפתוח את ההגדרות", "Ask whoever set up the phone to add budget · Tap for Settings"),
                systemImage: "creditcard",
                tint: .orange,
                action: .openEngineSettings
            )
        case .noInternet where engineFailure?.cloudTimedOut == true:
            self.init(title: CaptionProblemText.temporarilyUnavailable(engine: engine), detail: tr("הקישו כדי לנסות שוב", "Tap to try again"), systemImage: "clock", tint: .orange, action: .retry)
        case .noInternet where engineFailure?.cloudSecureLinkFailed == true:
            self.init(
                title: tr("אי אפשר ליצור חיבור מאובטח", "Can’t make a secure connection"),
                detail: tr("ייתכן שהרשת דורשת התחברות או חוסמת את השירות · הקישו כדי לנסות שוב", "The network may need a sign-in or be blocking the service · Tap to try again"),
                systemImage: "lock.slash",
                tint: .orange,
                action: .retry
            )
        case .noInternet:
            self.init(
                title: tr("אין חיבור לאינטרנט", "No internet connection"),
                detail: tr("התמלול בענן צריך חיבור לאינטרנט · הקישו כדי לנסות שוב", "Cloud transcription needs the internet · Tap to try again"),
                systemImage: "wifi.slash",
                tint: .orange,
                action: .retry
            )
        case .homeServerUnreachable where HomeServer.missingAddress(engineFailure):
            self.init(
                title: HomeServer.rejectionTitle(detail: engineFailure?.detail),
                detail: tr("בקשו ממי שהגדיר את הטלפון לסרוק שוב את קוד ה־QR · הקישו כדי לפתוח את ההגדרות", "Ask whoever set up the phone to scan the QR code again · Tap for Settings"),
                systemImage: "key",
                tint: .orange,
                action: .openEngineSettings
            )
        case .homeServerUnreachable where HomeServer.languageNotCovered(engineFailure):
            self.init(
                title: HomeServer.languageNotCoveredTitle(language: spokenLanguage),
                detail: tr("הקישו כדי לעבור למנוע אחר בהגדרות", "Tap to switch engines in Settings"),
                systemImage: "globe",
                tint: .orange,
                action: .openEngineSettings
            )
        case .homeServerUnreachable where HomeServer.answeredWrongly(engineFailure):
            self.init(
                title: HomeServer.answeredWronglyText(detail: engineFailure?.detail),
                detail: tr("הקישו כדי לנסות שוב", "Tap to try again"),
                systemImage: "desktopcomputer.trianglebadge.exclamationmark",
                tint: .orange,
                action: .retry
            )
        case .homeServerUnreachable where HomeServer.refusedPlainAddress(engineFailure):
            // The phone itself refuses a plain ws:// address out on the
            // internet, before asking: the computer may well be on, and only
            // the address in Settings can change that.
            self.init(
                title: tr("אין חיבור למחשב בבית", "Can’t reach the home computer"),
                detail: tr("מחוץ לרשת הביתית צריך להשתמש בכתובת שמתחילה ב־wss:// · הקישו כדי לפתוח את ההגדרות", "Outside the home network, use the address that starts with wss:// · Tap for Settings"),
                systemImage: "desktopcomputer.trianglebadge.exclamationmark",
                tint: .orange,
                action: .openEngineSettings
            )
        case .homeServerUnreachable:
            self.init(
                title: tr("אין חיבור למחשב בבית", "Can’t reach the home computer"),
                detail: HomeServer.unreachableDetail(localNetworkHint: true),
                systemImage: "desktopcomputer.trianglebadge.exclamationmark",
                tint: .orange,
                action: .retry
            )
        case .homeServerRejected:
            self.init(
                title: HomeServer.rejectionTitle(detail: engineFailure?.detail),
                detail: tr("בקשו ממי שהגדיר את הטלפון לסרוק שוב את קוד ה־QR · הקישו כדי לפתוח את ההגדרות", "Ask whoever set up the phone to scan the QR code again · Tap for Settings"),
                systemImage: "key",
                tint: .orange,
                action: .openEngineSettings
            )
        case .temporarilyUnavailable:
            self.init(title: CaptionProblemText.temporarilyUnavailable(engine: engine), detail: tr("הקישו כדי לנסות שוב", "Tap to try again"), systemImage: "clock", tint: .orange, action: .retry)
        case .other, .none:
            self.init(title: CaptionProblemText.unavailable(engine: engine), detail: tr("הקישו כדי לנסות שוב", "Tap to try again"), systemImage: "exclamationmark.triangle", tint: .red, action: .retry)
        }
    }

    /// How long a download has left, in words and never falsely precise.
    static func remainingText(seconds: Double) -> String {
        switch seconds {
        case ..<60: return tr("עוד פחות מדקה", "Less than a minute left")
        case ..<90: return tr("עוד כדקה", "About a minute left")
        case ..<(59.5 * 60):
            let minutes = Int((seconds / 60).rounded())
            return minutes == 2 ? tr("עוד כשתי דקות", "About 2 minutes left") : ConversationStats.aboutMinutesLeftText(minutes)
        default: return tr("עוד יותר משעה", "More than an hour left")
        }
    }

    private static var damagedModelRemoved: String { CaptionProblemText.damagedModelRemoved }

    /// "450 MB", or "1.3 GB" once it's that big, in the same decimal
    /// units as the model list and the Settings app, written in Ozen's
    /// language ("1,3 Go" in French). Rounded up: this is how much room
    /// to free, and freeing a little less wouldn't do.
    static func sizeText(megabytes: Int) -> String {
        ByteSize.roundedUp(megabytes: megabytes)
    }
}
