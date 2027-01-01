import Foundation

/// Tells her, once, that captions stopped while the phone was put away.
///
/// With the phone in a pocket or on the table with the screen off, the
/// doorbell and name alerts are the whole point of leaving captions on.
/// When captions stop there and may not come back by themselves,
/// those alerts stop too, and nothing on a dark screen says so. Ways
/// that can happen:
///
/// - a failure automatic recovery won't retry, or has given up on;
/// - a microphone retry that might not run while iOS suspends the app;
/// - a phone call ends but iOS never hands the microphone back, which it
///   doesn't promise to do;
/// - something that is not a call (an alarm, Siri, another app recording)
///   takes the microphone and, for a minute, doesn't give it back. iOS
///   doesn't promise to say when that ends either, and the app is not
///   taking the microphone back from it: whatever started it may be audio
///   she chose. She is only told.
///
/// The notice is withdrawn from Notification Center once captions run
/// again, or are paused or stopped on purpose, so an old "stopped" never
/// sits under a working app.
public struct StoppedCaptionsNotice: Sendable, Equatable {
    public enum Cause: Sendable, Equatable {
        /// A failure to report, after a grace period if the microphone may return.
        case failed(PipelineFailure, FailureContext = FailureContext())
        /// The call is over, but the microphone didn't come back.
        case callEnded
        /// Something other than a call has the microphone.
        case otherAppHasMicrophone
        case soundAlertsPausedByAnotherApp
        case soundAlertsStoppedAfterCall
        /// Sound alerts are on, but the classifier keeps failing.
        case soundAlertsNotWorking
        case soundAlertsMicrophoneSilent
        /// Sounds alone were listened for, and the microphone stopped and did not come back.
        case soundAlertsStopped

        public func includingSoundWarning(_ detail: String) -> String {
            guard case .failed(_, let context) = self, context.soundAlertsStopped else { return detail }
            return StoppedCaptionsNotice.title(for: .soundAlertsStopped) + " · " + detail
        }

        var isMicrophoneRetry: Bool {
            if case .failed(_, let context) = self { return context.retryingMicrophone }
            return false
        }

        var isSoundWarning: Bool {
            self == .soundAlertsNotWorking || self == .soundAlertsMicrophoneSilent
        }
    }

    /// What the notice needs to name a failure the way the caption screen does.
    public struct FailureContext: Sendable, Equatable {
        public var engine: TranscriptionEngineKind?
        public var spokenLanguage: UILanguage
        /// The address the person typed for the home computer, carried only for a computer that did not answer.
        public var homeServerAddress: String?
        var retryingMicrophone = false
        var soundAlertsStopped = false

        public init(engine: TranscriptionEngineKind? = nil, spokenLanguage: UILanguage = .hebrew, homeServerAddress: String? = nil) {
            self.engine = engine
            self.spokenLanguage = spokenLanguage
            self.homeServerAddress = homeServerAddress
        }
    }

    public indirect enum Update: Sendable, Equatable {
        case post(AlertNotificationContent)
        case withdraw(identifier: String)
        /// Deliver `content` after `after` seconds unless cancelled first. The
        /// app may be suspended by then, so the system keeps the timer.
        case schedule(AlertNotificationContent, after: TimeInterval)
        /// Drop the scheduled notice, and the delivered one if it went out.
        case cancelScheduled(identifier: String)
        /// The cause changed: do `old` (drop what was told for the previous
        /// cause), then `new` (tell the new one by its own rule).
        case replace(old: Update, new: Update)
        /// The notice is already up and the cause changed to another one that
        /// is told at once: change its words in place, with no sound, buzz or
        /// banner. The stop was already told; only the reason is brought up to date.
        case revise(AlertNotificationContent)
        /// Like `revise`, but what she has to do changed, so the same notice
        /// goes out again with its normal alert. At most once per stop.
        case realert(AlertNotificationContent)
    }

    /// How long another app has to keep the microphone before she is told.
    public static let otherAppDelay: TimeInterval = 60

    /// How long sound alerts have to keep failing before she is told while the app is away.
    public static let soundAlertsDelay: TimeInterval = 60

    /// Sound alerts that fail, recover and fail again count their time not
    /// working across this many seconds, so a phone that keeps flapping is
    /// still told instead of restarting the minute on every recovery.
    public static let soundAlertsWindow: TimeInterval = 600

    /// The least wait before the away notice once the minute is already used up.
    public static let soundAlertsMinimumDelay: TimeInterval = 5

    public static let identifier = "captions-stopped"
    /// When the stop she was told about first happened (wall clock), nil while no notice is up.
    /// A revision brings the words up to date but not this: the notice's own
    /// time is the time of the latest delivery, and she reads it in the morning.
    public private(set) var stoppedAt: Date?
    /// A notice is sitting in Notification Center.
    private var posted = false
    /// What is sitting there was scheduled for later, not delivered now.
    private var postedAsSchedule = false
    /// The words of the notice that went out at once, to tell when a new cause needs other ones.
    private var postedContent: AlertNotificationContent?
    /// What she was last told to do, and whether the one second alert of this stop is spent.
    private var shownAction: Action?
    private var realerted = false
    /// The stop she has been told about: by the notice, or by opening the
    /// app and seeing the status. Not told again until captions run, but a
    /// different cause is told by itself.
    private var toldCause: Cause?
    /// When the away notice for sound alerts was scheduled, while it waits.
    private var soundAlertsScheduledAt: TimeInterval?
    private var soundAlertsScheduledDelay: TimeInterval = 0
    /// The away notice for sound alerts went out and is being kept through
    /// recoveries, so a phone that flaps all night buzzes once, not every
    /// cycle. `soundAlertsRecoveredAt` is nil while they are down.
    private var soundAlertsDelivered = false
    private var soundAlertsRecoveredAt: TimeInterval?
    /// Stretches of sound alerts not working that were waiting on the away
    /// notice and ended before it was delivered, or after: (end, seconds).
    private var soundAlertsStretches: [Stretch] = []

    private struct Stretch: Sendable, Equatable {
        let end: TimeInterval
        let seconds: TimeInterval
    }

    public init() {}

    /// A stop that needs a notice, including a microphone retry that
    /// might not run in the background. A deliberate pause stays quiet.
    ///
    /// `callEndedDuringInterruption` is true once a call that took the
    /// microphone is known to be over while iOS still hasn't said the
    /// interruption ended. Until then an interruption is someone on the
    /// phone, which is no news to her. `interruptedByCall` is true when a
    /// call is, or was during this interruption, going on; `soundsOnlyChosen`
    /// is true while only sound alerts are listened for, which leaves the
    /// phase idle or paused although something is running. An interruption
    /// without one is something else using the microphone.
    public static func cause(
        phase: PipelinePhase,
        retryScheduled: Bool,
        systemInterrupted: Bool,
        interruptedByCall: Bool,
        callEndedDuringInterruption: Bool,
        soundsOnlyChosen: Bool = false,
        soundAlertsNotWorking: Bool = false,
        soundAlertsMicrophoneSilent: Bool = false,
        soundsOnlyStopped: Bool = false,
        soundAlertsEnabled: Bool = false,
        listeningForSoundsOnly: Bool = false,
        engine: TranscriptionEngineKind? = nil,
        spokenLanguage: UILanguage = .hebrew,
        homeServerAddress: String? = nil
    ) -> Cause? {
        if systemInterrupted {
            // A failure during the call is retried once the call gives the
            // microphone back, so what matters is only whether it did.
            guard phase.isListening || phase.failure != nil || soundsOnlyChosen else { return nil }
            if callEndedDuringInterruption { return soundsOnlyChosen ? .soundAlertsStoppedAfterCall : .callEnded }
            if interruptedByCall { return nil }
            return soundsOnlyChosen ? .soundAlertsPausedByAnotherApp : .otherAppHasMicrophone
        }
        if soundsOnlyStopped { return .soundAlertsStopped }
        let warning: Cause = soundAlertsMicrophoneSilent ? .soundAlertsMicrophoneSilent : .soundAlertsNotWorking
        // A microphone failure releases the audio session. iOS can suspend
        // the app before the retry runs, so leave the timer with the system.
        if retryScheduled, let failure = phase.failure, AutoRecoveryPolicy.schedule(for: failure) == .microphone {
            var context = FailureContext(engine: engine, spokenLanguage: spokenLanguage)
            context.retryingMicrophone = true
            return .failed(failure, context)
        }
        guard let failure = phase.failure, !retryScheduled else { return soundAlertsNotWorking ? warning : nil }
        // Starts by itself as soon as the phone is on Wi-Fi.
        if failure.engineUnavailability?.kind == .waitingForWiFi { return soundAlertsNotWorking ? warning : nil }
        let address = failure.engineUnavailability?.kind == .homeServerUnreachable ? homeServerAddress : nil
        var context = FailureContext(engine: engine, spokenLanguage: spokenLanguage, homeServerAddress: address)
        if soundAlertsEnabled, !listeningForSoundsOnly, failure.kind == .engineUnavailable {
            switch failure.engineUnavailability?.kind {
            case .cloudKeyNeeded, .cloudOutOfCredit, .cloudLanguageNotCovered, .homeServerRejected, .modelLoadFailed, .languageNotSupportedOnDevice:
                context.soundAlertsStopped = true
            default: break
            }
        }
        return .failed(failure, context)
    }

    /// What to do with the phone's notifications given the current `cause`.
    /// Nothing is posted while the app is on screen (the status already
    /// says it), or when she turned notifications from the app off.
    ///
    /// `soundAlertsMeantToRun` is false once sound alerts were turned off, or
    /// captions paused or stopped on purpose: a "not working" notice that was
    /// kept through recoveries is then withdrawn with the rest.
    ///
    /// Opening the app while captions are still stopped takes the notice
    /// away: the status says the same thing, and a notice left behind sat
    /// in Notification Center for as long as the problem lasted. Putting
    /// the phone away again doesn't post it a second time.
    public mutating func update(for cause: Cause?, appIsActive: Bool, isEnabled: Bool, soundAlertsMeantToRun: Bool = true, starting: Bool = false, now: TimeInterval = ProcessInfo.processInfo.systemUptime, wallClock: Date = Date()) -> Update? {
        if toldCause?.isMicrophoneRetry == true {
            if !isEnabled {
                toldCause = nil
                return withdrawIfPosted(now: now)
            }
            // Starting a retry does not mean the microphone is back yet.
            if starting, cause == nil, !appIsActive { return nil }
        }
        guard let cause else {
            toldCause = nil
            if soundAlertsMeantToRun, keepsDeliveredNotice(now: now) { return nil }
            return withdrawIfPosted(now: now)
        }
        let changed = toldCause.map { !Self.sameStop($0, cause) } ?? false
        if appIsActive {
            if changed { toldCause = nil }
            return withdrawIfPosted(now: now)
        }
        if changed {
            toldCause = nil
            if !isEnabled { return withdrawIfPosted(now: now) }
        }
        if isEnabled, cause.isSoundWarning, keepsDeliveredNotice(now: now) {
            soundAlertsRecoveredAt = nil
            toldCause = cause
            let action = Self.action(for: cause)
            guard shownAction != action else { return nil }
            shownAction = action
            let content = Self.content(for: cause)
            guard action == .checkMicrophone, !realerted else { return .revise(content) }
            realerted = true
            return .realert(content)
        }
        if isEnabled, posted, !postedAsSchedule, !Self.isDelayed(cause), let shown = postedContent {
            let content = Self.content(for: cause)
            toldCause = cause
            guard content != shown else { return nil }
            postedContent = content
            let action = Self.action(for: cause)
            let changesWhatToDo = shownAction != action
            shownAction = action
            guard changesWhatToDo, !realerted else { return .revise(content) }
            realerted = true
            return .realert(content)
        }
        guard isEnabled, toldCause == nil else { return nil }
        let old = withdrawIfPosted(now: now)
        posted = true
        toldCause = cause
        shownAction = Self.action(for: cause)
        realerted = false
        let new: Update
        if Self.isDelayed(cause) {
            postedAsSchedule = true
            postedContent = nil
            let delay = cause.isSoundWarning ? soundAlertsDelayLeft(now: now) : Self.otherAppDelay
            soundAlertsScheduledAt = cause.isSoundWarning ? now : nil
            soundAlertsScheduledDelay = delay
            new = .schedule(Self.content(for: cause), after: delay)
        } else {
            postedAsSchedule = false
            let content = Self.content(for: cause)
            postedContent = content
            stoppedAt = wallClock
            new = .post(content)
        }
        guard let old else { return new }
        return .replace(old: old, new: new)
    }

    /// The causes that post at once are one stop, so a failure turning into a
    /// call that didn't end well is not told twice (its words are only
    /// brought up to date, see `revise`); each delayed cause is its own.
    private static func sameStop(_ a: Cause, _ b: Cause) -> Bool {
        if a.isMicrophoneRetry && b.isMicrophoneRetry { return true }
        return isDelayed(a) || isDelayed(b) ? a == b : true
    }

    private static func isDelayed(_ cause: Cause) -> Bool {
        cause == .otherAppHasMicrophone || cause == .soundAlertsPausedByAnotherApp || cause.isSoundWarning || cause.isMicrophoneRetry
    }

    /// The minute of sound alerts not working is counted over the last
    /// `soundAlertsWindow` seconds, not from the latest failure: failing for
    /// 50 seconds, working for 20 and failing again leaves 10 seconds to go.
    private mutating func soundAlertsDelayLeft(now: TimeInterval) -> TimeInterval {
        soundAlertsStretches.removeAll { now - $0.end > Self.soundAlertsWindow }
        let used = soundAlertsStretches.reduce(0) { $0 + $1.seconds }
        return max(Self.soundAlertsMinimumDelay, min(Self.soundAlertsDelay, Self.soundAlertsDelay - used))
    }

    /// A notice that already went out stays until
    /// sound alerts have worked for the whole window; otherwise it is dropped as usual.
    private mutating func keepsDeliveredNotice(now: TimeInterval) -> Bool {
        if !soundAlertsDelivered, posted, let since = soundAlertsScheduledAt, now - since >= soundAlertsScheduledDelay {
            soundAlertsDelivered = true
            soundAlertsScheduledAt = nil
            soundAlertsRecoveredAt = nil
        }
        guard soundAlertsDelivered else { return false }
        let recovered = soundAlertsRecoveredAt ?? now
        soundAlertsRecoveredAt = recovered
        return now - recovered <= Self.soundAlertsWindow
    }

    private mutating func withdrawIfPosted(now: TimeInterval) -> Update? {
        soundAlertsDelivered = false
        soundAlertsRecoveredAt = nil
        guard posted else { return nil }
        if let since = soundAlertsScheduledAt {
            soundAlertsStretches.append(Stretch(end: now, seconds: max(0, now - since)))
            soundAlertsScheduledAt = nil
        }
        posted = false
        stoppedAt = nil
        shownAction = nil
        realerted = false
        return postedAsSchedule ? .cancelScheduled(identifier: Self.identifier) : .withdraw(identifier: Self.identifier)
    }

    /// The words of a revised notice with the time of the first stop added, so
    /// the time iOS shows for the latest delivery is not the only clue.
    public static func revised(_ content: AlertNotificationContent, since: Date?, timeZone: TimeZone = .current) -> AlertNotificationContent {
        guard let since else { return content }
        let style = Date.FormatStyle(date: .omitted, time: .shortened, locale: Localization.locale, timeZone: timeZone)
        let clock = since.formatted(style)
        let sentence = tr("העצירה הראשונה הייתה ב־%1.", "The first stop was at %1.", args: ["\(clock)"])
        let line = TimeArticle.agreeing(sentence, time: clock)
        return AlertNotificationContent(
            identifier: content.identifier,
            title: content.title,
            body: content.body + " " + line,
            threadIdentifier: content.threadIdentifier,
            isUrgent: content.isUrgent
        )
    }

    static func content(for cause: Cause) -> AlertNotificationContent {
        AlertNotificationContent(
            identifier: identifier,
            title: title(for: cause),
            body: cause.includingSoundWarning(body(for: cause)),
            threadIdentifier: "status",
            isUrgent: true
        )
    }

    public static var soundAlertsNotWorkingTitle: String {
        tr("ההתראות על צלילים לא פועלות", "Sound alerts aren’t working")
    }

    public static var soundAlertsNotWorkingDetail: String {
        tr(
            "הזיהוי של צלילים לא עובד כרגע, ולכן ייתכן שלא תקבלו התראה על צלצול בדלת, אזעקה או בכי של תינוק. אוזן ממשיכה לנסות.",
            "Ozen can’t recognize sounds right now, so you may miss a doorbell, an alarm or a baby crying. It keeps trying."
        )
    }

    public static var soundAlertsMicrophoneSilentDetail: String {
        tr(
            "המיקרופון שולח רק שקט, ולכן ייתכן שלא תקבלו התראה על צלצול בדלת, אזעקה או בכי של תינוק. בדקו שהמיקרופון מחובר ושאפליקציה אחרת או הגדרות הטלפון לא חוסמות אותו. אוזן ממשיכה להאזין.",
            "The microphone is sending only silence, so you may miss a doorbell, an alarm or a baby crying. Check that the microphone is connected and that no other app or phone setting blocks it. Ozen keeps listening."
        )
    }

    private static func title(for cause: Cause) -> String {
        switch cause {
        case .soundAlertsNotWorking, .soundAlertsMicrophoneSilent: return soundAlertsNotWorkingTitle
        case .failed(let failure, _) where failure.soundsOnlyRetry != nil:
            fallthrough
        case .soundAlertsStopped, .soundAlertsStoppedAfterCall: return tr("ההתראות על צלילים נעצרו", "Sound alerts stopped")
        case .soundAlertsPausedByAnotherApp: return tr("ההתראות על צלילים מושהות", "Sound alerts paused")
        case .otherAppHasMicrophone: return tr("הכתוביות מושהות", "Captions paused")
        default: return tr("הכתוביות נעצרו", "Captions stopped")
        }
    }

    private static func body(for cause: Cause) -> String {
        switch cause {
        case .soundAlertsMicrophoneSilent: return soundAlertsMicrophoneSilentDetail
        case .soundAlertsNotWorking:
            return soundAlertsNotWorkingDetail
        case .soundAlertsStopped:
            return tr(
                "המיקרופון הפסיק לפעול ולא חזר. פתחו את אוזן כדי להפעיל שוב את ההתראות על צלילים.",
                "The microphone stopped and didn’t come back. Open Ozen to turn sound alerts on again."
            )
        case .soundAlertsPausedByAnotherApp:
            return tr(
                "אפליקציה אחרת משתמשת במיקרופון. פתחו את אוזן כדי לחדש את ההתראות על צלילים.",
                "Another app is using the microphone. Open Ozen to resume sound alerts."
            )
        case .soundAlertsStoppedAfterCall:
            return tr(
                "ההתראות על צלילים לא חזרו אחרי השיחה. פתחו את אוזן כדי להמשיך.",
                "Sound alerts didn’t resume after the call. Open Ozen to continue."
            )
        case .otherAppHasMicrophone:
            return tr(
                "אפליקציה אחרת משתמשת במיקרופון, ולכן הכתוביות וההתראות על צלילים מושהות. פתחו את אוזן כדי להחזיר אותן.",
                "Another app is using the microphone, so captions and sound alerts are paused. Open Ozen to bring them back."
            )
        case .callEnded:
            return tr(
                "אחרי שיחת הטלפון הכתוביות לא חזרו לבד. פתחו את אוזן כדי להמשיך.",
                "After the call, captions didn’t come back on their own. Open Ozen to continue."
            )
        case .failed(let failure, let context):
            switch (failure.kind, failure.engineUnavailability?.kind) {
            case (.microphonePermissionDenied, _):
                return tr(
                    "לאוזן אין הרשאה להשתמש במיקרופון. פתחו את האפליקציה כדי לתקן את זה.",
                    "Ozen doesn’t have permission to listen. Open the app to fix it."
                )
            case (_, .speechRecognitionRestricted?):
                return tr(
                    "זיהוי הדיבור חסום בטלפון הזה. אשרו אותו ב״זמן מסך״, או בקשו ממי שמנהל את הטלפון.",
                    "Speech recognition is blocked on this phone. Allow it in Screen Time, or ask whoever manages the phone."
                )
            case (_, .permissionDenied?):
                return tr(
                    "לאוזן אין הרשאה לזיהוי דיבור. פתחו את האפליקציה כדי לתקן את זה.",
                    "Ozen doesn’t have permission for speech recognition. Open the app to fix it."
                )
            case (_, .notEnoughStorage?):
                return tr(
                    "אין מספיק מקום בטלפון. פתחו את אוזן כדי לראות פרטים.",
                    "There isn’t enough space on the phone. Open Ozen for details."
                )
            case (.noAudioInputs, _):
                return tr(
                    "לא נמצא מיקרופון. פתחו את אוזן כדי להמשיך.",
                    "No microphone was found. Open Ozen to continue."
                )
            case (_, .cloudKeyNeeded?):
                return tr(
                    "יש בעיה במפתח של התמלול בענן. פתחו את אוזן כדי לראות פרטים.",
                    "There’s a problem with the cloud transcription key. Open Ozen for details."
                )
            case (_, .cloudLanguageNotCovered?):
                return tr(
                    "השירות הזה לא מתמלל את השפה הזו. פתחו את אוזן ובחרו שירות אחר.",
                    "This service can’t caption this language. Open Ozen and choose another service."
                )
            case (_, .cloudOutOfCredit?):
                return tr(
                    "נגמר הקרדיט לתמלול בענן. פתחו את אוזן כדי לראות פרטים.",
                    "Cloud transcription’s budget ran out. Open Ozen for details."
                )
            case (_, .noInternet?) where failure.engineUnavailability?.cloudTimedOut == true:
                return tr("התמלול בענן לא זמין כרגע. פתחו את אוזן כדי להמשיך.", "Cloud transcription isn’t available right now. Open Ozen to continue.")
            case (_, .noInternet?) where failure.engineUnavailability?.cloudSecureLinkFailed == true:
                return tr(
                    "אי אפשר ליצור חיבור מאובטח לשירות התמלול. ייתכן שהרשת דורשת התחברות או חוסמת אותו. פתחו את אוזן ונסו שוב, או עברו לרשת אחרת.",
                    "Ozen can’t make a secure connection to the cloud service. The network may need a sign-in or may be blocking it. Open Ozen and try again, or switch to another network."
                )
            case (_, .noInternet?):
                return tr(
                    "אין חיבור לאינטרנט, והתמלול בענן לא יכול לעבוד בלעדיו. פתחו את אוזן ונסו שוב, או בקשו ממי שהגדיר את הטלפון לעבור לזיהוי הדיבור שבטלפון.",
                    "There’s no internet, and cloud transcription needs it. Open Ozen and try again, or ask whoever set up the phone to switch to the phone’s own speech recognition."
                )
            case (_, .homeServerUnreachable?) where failure.engineUnavailability?.detail == HomeServer.waitingApproval:
                return HomeServer.waitingText()
            case (_, .homeServerRejected?) where failure.engineUnavailability?.detail == HomeServer.declined:
                return HomeServer.declinedText()
            case (_, .homeServerUnreachable?) where HomeServer.refusedPlainAddress(failure.engineUnavailability):
                return HomeServer.plainAddressRefusedText()
            case (_, .homeServerUnreachable?) where HomeServer.missingAddress(failure.engineUnavailability):
                return tr("הכתובת או הקוד חסרים. פתחו את אוזן כדי להמשיך.", "The address or code is missing. Open Ozen to continue.")
            case (_, .homeServerUnreachable?) where HomeServer.languageNotCovered(failure.engineUnavailability):
                return HomeServer.languageNotCoveredNoticeText()
            case (_, .homeServerUnreachable?) where HomeServer.answeredWrongly(failure.engineUnavailability):
                return HomeServer.answeredWronglyText(detail: failure.engineUnavailability?.detail) + " " + tr("פתחו את אוזן כדי להמשיך.", "Open Ozen to continue.")
            case (_, .homeServerUnreachable?):
                return HomeServer.unreachableText(address: context.homeServerAddress ?? "")
            case (_, .homeServerRejected?) where failure.engineUnavailability?.detail == HomeServer.pairingChanged:
                return tr(
                    "הצימוד עם המחשב השתנה. פתחו את אוזן וסרקו שוב את קוד ה־QR שלו.",
                    "The computer’s pairing changed. Open Ozen and scan its QR code again."
                )
            case (_, .homeServerRejected?) where failure.engineUnavailability?.detail == HomeServer.noCode:
                return tr(
                    "אין בטלפון קוד צימוד למחשב בבית. פתחו את אוזן וסרקו את קוד ה־QR שלו.",
                    "No pairing code for the home computer is saved on this phone. Open Ozen and scan its QR code."
                )
            case (_, .homeServerRejected?):
                return tr(
                    "המחשב לא קיבל את קוד הצימוד. פתחו את אוזן וסרקו שוב את קוד ה־QR שלו.",
                    "The computer didn’t accept the pairing code. Open Ozen and scan its QR code again."
                )
            default:
                return Self.namedProblem(failure, context) ?? Self.openOzenToContinue
            }
        }
    }
}
