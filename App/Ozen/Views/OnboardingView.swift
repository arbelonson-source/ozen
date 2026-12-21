import SwiftUI
import UIKit
import OzenKit
import OzenPlatform

/// First launch. Seven short pages in large type: what the app is, how it
/// works, the language people around her speak, which engine (with the model download explained before it
/// happens), the microphone permission asked with a reason, the words
/// that should buzz the phone (her name), and go.
struct OnboardingView: View {
    @Bindable var viewModel: LiveCaptionViewModel
    @State private var page = 0
    @State private var microphone: AudioPermission?
    @State private var notificationsAllowed: Bool?
    @State private var requesting = false
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Step: CaseIterable {
        case welcome, howItWorks, language, engine, model, microphone, name, ready
    }

    /// The model page only when the engine on the phone is the one that
    /// uses a speech model.
    private var steps: [Step] {
        Step.allCases.filter { $0 != .model || viewModel.settings.engine == .whisperKit }
    }

    /// Shown again from Settings, the model in use is one the person
    /// already chose: the model page used to put the recommended one back
    /// without a word as it opened.
    @State private var pickedModel: Bool
    @State private var finishing = false

    init(viewModel: LiveCaptionViewModel) {
        self.viewModel = viewModel
        _pickedModel = State(initialValue: viewModel.settings.walkthroughModelPicked)
    }

    /// UI test walkthroughs can't answer iOS's own prompts; there, Next on
    /// the microphone page answers yes for them.
    private static var answersPermissionsForScreenshots: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-uiTestScreenshots")
        #else
        false
        #endif
    }

    private static var forcesNotificationDenial: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-uiTestNotificationsDenied")
        #else
        false
        #endif
    }

    var body: some View {
        TabView(selection: $page) {
            ForEach(Array(steps.enumerated()), id: \.element) { index, step in
                pageView(for: step).tag(index)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .always))
        .indexViewStyle(.page(backgroundDisplayMode: .always))
        // Set here, before the safe-area inset composes in the footer:
        // applied after that instead, this same identifier turned up on
        // every descendant it touched (the page indicator, Skip, Next),
        // silently overwriting each one's own -- "onboardingNextButton"
        // was never missing, it just read back as "onboardingScreen".
        .accessibilityIdentifier("onboardingScreen")
        #if DEBUG
        .task {
            if Self.forcesNotificationDenial {
                microphone = .granted
                notificationsAllowed = false
            }
        }
        #endif
        // A plain VStack sibling let the footer's own height compete with
        // the TabView for room at the largest accessibility text sizes:
        // the page dots (drawn inside the TabView's own bounds, not
        // reserved space) ended up overlapping page text, and on some
        // pages the footer was pushed out of the accessible hierarchy
        // entirely. A safe-area inset instead reserves real space for
        // both, unconditionally, and every page's own ScrollView already
        // respects that safe area on its own.
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 0) {
                Color.clear.frame(height: 24)
                footer
                    .padding(.horizontal, 24)
                    .padding(.bottom, 16)
            }
            .background(Color(.systemBackground))
        }
        .background(Color(.systemBackground))
        // Only the caption screen carries out Siri and Shortcut requests.
        // One made during these pages would otherwise wait and happen when
        // she finishes, long after it was asked: a sentence said out loud
        // out of nowhere, or captions that don't start.
        .task(id: PendingAppAction.shared.serial) {
            PendingAppAction.shared.discardAll()
        }
        // Seven pages to read, a permission to grant, a name to type: long
        // enough that the phone's own lock timeout can end onboarding
        // partway through. The caption screen manages this on its own
        // once it's showing (see `ScreenAwakePolicy`); onboarding has no
        // pipeline phase to key that off, so it simply holds the screen
        // awake for as long as it's on screen at all. It doesn't switch
        // this off on the way out: the caption screen sets it the moment
        // it appears, and this page only disappears once the fade between
        // them ends, which used to undo that just as the first model
        // download began and let the phone lock and stall it.
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onChange(of: page) { oldPage, newPage in
            if newPage > oldPage, steps.indices.contains(oldPage), steps[oldPage] == .microphone,
               let unasked = pendingPermission(on: oldPage) {
                page = oldPage
                ask(unasked)
                return
            }
            announce(page: newPage)
        }
    }

    @ViewBuilder
    private func pageView(for step: Step) -> some View {
        switch step {
        case .welcome: welcomePage
        case .howItWorks: howItWorksPage
        case .language: languagePage
        case .engine: enginePage
        case .model: modelPage
        case .microphone: microphonePage
        case .name: namePage
        case .ready: readyPage
        }
    }

    private func title(of step: Step) -> String {
        switch step {
        case .welcome: return tr("אוזן", "Ozen")
        case .howItWorks: return tr("איך זה עובד", "How it works")
        case .language: return tr("באיזו שפה מדברים סביבכם?", "Which language do people around you speak?")
        case .engine: return tr("הכנה חד־פעמית", "One-time setup")
        case .model: return tr("בחירת מודל הדיבור", "Choose the speech model")
        case .microphone: return tr("המיקרופון", "The microphone")
        case .name: return tr("כשקוראים לכם", "When you’re called")
        case .ready: return tr("הכול מוכן", "Ready")
        }
    }

    private func announce(page newPage: Int) {
        guard UIAccessibility.isVoiceOverRunning else { return }
        let titles = steps.map(title(of:))
        guard titles.indices.contains(newPage) else { return }
        let text = OnboardingPageAnnouncement.text(page: newPage, total: titles.count, title: titles[newPage])
        let announcement = NSAttributedString(string: text, attributes: [.accessibilitySpeechQueueAnnouncement: true])
        UIAccessibility.post(notification: .announcement, argument: announcement)
    }

    // MARK: - Pages

    private var welcomePage: some View {
        OnboardingPage(symbol: "ear", title: tr("אוזן", "Ozen")) {
            Text(tr("כתוביות בזמן אמת לכל שיחה.", "Live captions for conversation."))
            Text(tr("מה שאומרים לידכם מופיע על המסך באותיות גדולות, תוך כדי הדיבור.", "What’s said near you appears on the screen, in large letters, as it’s spoken."))
            if viewModel.settings.engine == .homeServer {
                Text(tr("הקול נשלח רק למחשב של המשפחה בבית, ורק בזמן שהכתוביות פועלות.", "The audio goes only to the family’s computer at home, and only while captions are on."))
            } else if !viewModel.settings.audioLeavesPhone {
                Text(tr("כברירת מחדל, הכול קורה בתוך הטלפון.", "By default it all happens on the phone."))
            }
        }
    }

    private var howItWorksPage: some View {
        OnboardingPage(symbol: "text.bubble", title: tr("איך זה עובד", "How it works")) {
            OnboardingRow(symbol: "mic.fill", text: tr("מניחים את הטלפון על השולחן, והכתוביות מופיעות מעצמן.", "Set the phone on the table, and the captions run on their own."))
            OnboardingRow(symbol: "person.2.fill", text: tr("האפליקציה מבדילה בין דוברים ויכולה ללמוד את השמות שלהם.", "The app tells speakers apart and can learn their names."))
            OnboardingRow(symbol: "bell.badge.fill", text: tr("היא מתריעה כשאומרים שמות שחשובים לכם, כשמצלצלים בדלת או כשיש אזעקה, ברטט שונה לכל אחד מהם.", "It alerts you to names that matter to you, and to a doorbell or alarm, with a different vibration for each."))
            OnboardingRow(symbol: "keyboard", text: tr("ואפשר גם להקליד תשובה, והטלפון יקריא אותה בקול.", "And you can type a reply, and the phone will speak it aloud."))
        }
    }

    /// Before the engine page, which then offers the model for it. Hebrew
    /// is chosen until she picks another.
    private var languagePage: some View {
        OnboardingPage(symbol: "globe", title: tr("באיזו שפה מדברים סביבכם?", "Which language do people around you speak?")) {
            VStack(spacing: 8) {
                ForEach(UILanguage.allCases, id: \.self) { language in
                    LanguageChoiceRow(name: language.spokenName, selected: viewModel.settings.spokenLanguage == language) {
                        Task { await viewModel.setSpokenLanguage(language) }
                    }
                }
            }
            Text(tr("הכתוביות נכתבות בשפה הזו. אפשר לשנות אותה בכל רגע בהגדרות.", "The captions are written in this language. You can change it anytime in Settings."))
                .font(.footnote)
                .foregroundStyle(.secondary)
            // Picked here, Amharic would otherwise look as good as Hebrew
            // until the captions showed otherwise.
            if let note = languageNote {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(.readable(.orange))
                    .accessibilityIdentifier("spokenLanguageNote")
            }
        }
        .announcing(languageNote ?? "", whenTurningTrue: languageNote != nil)
    }

    private var languageNote: String? {
        SpokenLanguageNote.text(for: viewModel.settings.spokenLanguage)
    }

    private var enginePage: some View {
        OnboardingPage(symbol: "cpu", title: tr("הכנה חד־פעמית", "One-time setup")) {
            // Scanning the home computer's QR code on a new phone lands here
            // with that engine already chosen; without its own card nothing
            // looked selected, and "recommended" quietly undid the pairing.
            if viewModel.settings.engine == .homeServer {
                EngineCard(
                    title: tr("המחשב בבית", "Home computer"),
                    subtitle: Self.pairedNote,
                    symbol: "desktopcomputer",
                    selected: true
                ) {}
            }
            EngineCard(
                title: viewModel.settings.spokenLanguage == .hebrew ? tr("עברית מדויקת (מומלץ)", "Accurate Hebrew (recommended)") : tr("מדויק (מומלץ)", "Accurate (recommended)"),
                subtitle: tr("הורדה חד־פעמית של קובץ בגודל של כ־%1 ב־Wi‑Fi, ואחריה כמה דקות של הכנה לטלפון. מאותו רגע הכול עובד גם בלי אינטרנט.", "Downloads a file of about %1 once, over Wi‑Fi, and takes a few minutes to set it up for the phone. After that it works without the internet.", args: ["\(modelSizeText)"]),
                symbol: "sparkles",
                selected: viewModel.settings.engine == .whisperKit
            ) {
                Task { await viewModel.setEngine(.whisperKit) }
            }
            if viewModel.settings.engine == .whisperKit {
                if let missing = modelStorageShortfall {
                    Label(tr("אין מספיק מקום בטלפון למודל הזה. צריך לפנות עוד %1.", "Not enough room on the phone for this model. %1 more needs to be freed up.", args: ["\(PhasePresentation.sizeText(megabytes: missing))"]), systemImage: "externaldrive.badge.exclamationmark")
                        .font(.callout)
                        .foregroundStyle(.readable(.red))
                }
            }
            EngineCard(
                title: tr("בלי הורדה", "No download"),
                subtitle: viewModel.settings.spokenLanguage == .hebrew
                    ? tr("זיהוי הדיבור של אפל, המובנה בטלפון. מתחיל מיד, אבל עברית זמינה רק בחלק מגרסאות iOS.", "Apple’s recognition, built into the phone. Starts right away, but Hebrew is only available on some iOS versions.")
                    : tr("זיהוי הדיבור של אפל, המובנה בטלפון. מתחיל מיד, אבל לא כל השפות זמינות.", "Apple’s recognition, built into the phone. Starts right away, but not every language is available."),
                symbol: "bolt.fill",
                selected: viewModel.settings.engine == .appleSpeech
            ) {
                Task { await viewModel.setEngine(.appleSpeech) }
            }
            Text(tr("אפשר להחליף בכל רגע בהגדרות.", "You can switch anytime in Settings."))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var modelPage: some View {
        OnboardingPage(symbol: "square.stack.3d.up", title: tr("בחירת מודל הדיבור", "Choose the speech model")) {
            Text(PhoneModelLanguage.modelPageIntro(for: viewModel.settings.spokenLanguage, usual: tr("אוזן הופכת דיבור לכתוביות בעזרת מודל דיבור שנשמר בטלפון. מודל גדול מבין יותר מילים, אבל צריך יותר מקום וזמן. המודל המומלץ כבר נבחר, ואפשר לשנות בכל רגע בהגדרות.", "Ozen turns speech into captions with a speech model kept on the phone. A bigger model understands more words but needs more room and time. The recommended one is already chosen, and you can change it anytime in Settings."), withoutModels: tr("אוזן הופכת דיבור לכתוביות בעזרת מודל דיבור שנשמר בטלפון.", "Ozen turns speech into captions with a speech model kept on the phone.")))
            ModelChoiceView(viewModel: viewModel) { variant in
                pickedModel = true
                Task { await viewModel.setWhisperModel(variant, byHand: true) }
            }
            if let missing = modelStorageShortfall {
                Label(tr("אין מספיק מקום בטלפון למודל הזה. צריך לפנות עוד %1.", "Not enough room on the phone for this model. %1 more needs to be freed up.", args: ["\(PhasePresentation.sizeText(megabytes: missing))"]), systemImage: "externaldrive.badge.exclamationmark")
                    .font(.callout)
                    .foregroundStyle(.readable(.red))
            }
            Button {
                Task { await checkPhone() }
            } label: {
                Label(tr("בדיקת הטלפון הזה", "Test this phone"), systemImage: "speedometer")
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .ozenGlassButton()
            .controlSize(.large)
            .accessibilityIdentifier("onboardingModelTestPhone")
            Button {
                pickedModel = false
                Task { await viewModel.setWhisperModel(viewModel.settings.recommendedWhisperVariant) }
                withAnimation(reduceMotion ? nil : .default) { page += 1 }
            } label: {
                Label(PhoneModelLanguage.keepModelTitle(for: viewModel.settings.recommendedWhisperVariant, language: viewModel.settings.spokenLanguage), systemImage: "checkmark")
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .ozenGlassButton(prominent: true)
            .controlSize(.large)
            .accessibilityIdentifier("onboardingModelKeepRecommended")
        }
        .task(id: viewModel.settings.spokenLanguage) { await checkPhone() }
    }

    private func checkPhone() async {
        await viewModel.testThisPhone()
        if WhisperModelCatalog.walkthroughReplaces(viewModel.settings.whisperModelVariant, for: viewModel.settings.spokenLanguage, chosen: pickedModel) {
            await viewModel.setWhisperModel(viewModel.settings.recommendedWhisperVariant)
        }
    }

    /// Changes as each answer arrives, so the page brings it into view:
    /// at the largest text sizes, or with the phone held sideways, both
    /// landed below the screen's edge after iOS's question closed.
    private var permissionAnswers: String? {
        microphone.map { "\($0)-\(String(describing: notificationsAllowed))" }
    }

    private var microphonePage: some View {
        OnboardingPage(symbol: "mic.circle", title: tr("המיקרופון", "The microphone"), scrollsDownOn: permissionAnswers) {
            Text(tr("כדי להציג כתוביות לשיחה, אוזן צריכה להאזין דרך המיקרופון.", "To caption the conversation, Ozen needs to listen through the microphone."))
            if !viewModel.settings.audioLeavesPhone {
                Text(tr("הקול לא יוצא מהטלפון, ולא נשמר אלא אם מסמנים בעיה.", "The sound doesn’t leave the phone, and it isn’t kept unless you mark a problem."))
            }
            switch microphone {
            case .granted:
                Label(tr("המיקרופון מאושר", "Microphone approved"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.readable(.green))
                    .font(.title3.weight(.semibold))
                    .accessibilityIdentifier("onboardingMicrophoneApproved")
                Text(tr("ועוד דבר אחד: כשהטלפון בכיס או נעול, אוזן יכולה להודיע לכם על צלצול בדלת, על אזעקה או על קריאה בשמכם.", "One more thing: when the phone is in a pocket or locked, Ozen can notify you about a doorbell, an alarm, or your name."))
                if let notificationsAllowed {
                    Label(notificationsAllowed ? tr("ההתראות מאושרות", "Notifications approved") : tr("ההתראות לא אושרו. אפשר לשנות את זה בהגדרות.", "No notifications. This can be changed in Settings."), systemImage: notificationsAllowed ? "checkmark.circle.fill" : "bell.slash")
                        .foregroundStyle(.readable(notificationsAllowed ? .green : .secondary))
                        .accessibilityIdentifier("onboardingNotificationsAnswered")
                    if OnboardingNotificationAdvice.showsSettingsButton(allowed: notificationsAllowed) {
                        Button {
                            if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                                openURL(url)
                            }
                        } label: {
                            Label(tr("פתיחת הגדרות הטלפון", "Open phone settings"), systemImage: "gear")
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .ozenGlassButton()
                        .controlSize(.large)
                        .accessibilityIdentifier("onboardingOpenNotificationSettings")
                    }
                }
            case .denied:
                VStack(alignment: .leading, spacing: 12) {
                    Label(tr("המיקרופון חסום", "Microphone blocked"), systemImage: "xmark.circle.fill")
                        .foregroundStyle(.readable(.red))
                        .font(.title3.weight(.semibold))
                    Text(tr("בלי מיקרופון אין כתוביות. אפשר לאשר גישה למיקרופון בהגדרות הטלפון.", "Without a microphone there are no captions. You can allow microphone access in the phone’s Settings."))
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            openURL(url)
                        }
                    } label: {
                        Label(tr("פתיחת הגדרות הטלפון", "Open phone settings"), systemImage: "gear")
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .ozenGlassButton()
                    .controlSize(.large)
                }
            case nil:
                EmptyView()
            }
        }
        // Said aloud too: with VoiceOver the answers appeared in silence,
        // and the reason for the notification question was never heard.
        .announcing(tr("המיקרופון מאושר", "Microphone approved") + ". " + tr("ועוד דבר אחד: כשהטלפון בכיס או נעול, אוזן יכולה להודיע לכם על צלצול בדלת, על אזעקה או על קריאה בשמכם.", "One more thing: when the phone is in a pocket or locked, Ozen can notify you about a doorbell, an alarm, or your name."), whenTurningTrue: microphone == .granted)
        .announcing(tr("המיקרופון חסום", "Microphone blocked") + ". " + tr("בלי מיקרופון אין כתוביות. אפשר לאשר גישה למיקרופון בהגדרות הטלפון.", "Without a microphone there are no captions. You can allow microphone access in the phone’s Settings."), whenTurningTrue: microphone == .denied)
        .announcing(tr("ההתראות מאושרות", "Notifications approved"), whenTurningTrue: notificationsAllowed == true)
        .announcing(tr("ההתראות לא אושרו. אפשר לשנות את זה בהגדרות.", "No notifications. This can be changed in Settings."), whenTurningTrue: notificationsAllowed == false)
        // Coming back from "Open phone settings" below: re-check rather
        // than leave this page stuck showing "blocked" after she just
        // fixed it. Asking again is safe once denied -- iOS answers with
        // the current status instead of showing the system prompt again.
        .task(id: "\(scenePhase)-\(String(describing: microphone))") {
            guard scenePhase == .active else { return }
            if microphone == .denied {
                microphone = await viewModel.requestMicrophonePermission()
            }
            guard microphone == .granted else { return }
            // A check still waiting when Next got her answer reads "never
            // asked" and would erase it, bringing the question back.
            let current = await AlertNotifier.shared.isAllowed()
            notificationsAllowed = OnboardingNotificationAdvice.statusOnReturn(
                current: current,
                known: notificationsAllowed,
                fixtureForcesDenial: Self.forcesNotificationDenial
            )
        }
    }

    /// The alert for her name only works once someone has typed the name
    /// in, and the screen for that is three levels deep in Settings; here
    /// it's asked for while the family member setting the phone up is
    /// still holding it.
    private var namePage: some View {
        OnboardingPage(symbol: "bell.and.waves.left.and.right", title: tr("כשקוראים לכם", "When you’re called")) {
            Text(tr("כשמישהו אומר את השם שלכם, הטלפון רוטט והשורה מסומנת, גם כשלא מסתכלים על המסך.", "When someone says your name, the phone vibrates and the line is highlighted, even when no one is looking at the screen."))
            NameAlertForm(viewModel: viewModel)
            Text(tr("אפשר להוסיף עוד מילים או למחוק מילים בהגדרות ← התראות ← מילים חשובות.", "More words can be added or removed in Settings → Alerts → Important words."))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var readyPage: some View {
        OnboardingPage(symbol: "checkmark.seal", title: tr("הכול מוכן", "Ready")) {
            switch viewModel.settings.engine.firstRunNote {
            case .modelDownload:
                Text(tr("בהפעלה הראשונה אוזן תוריד את מודל הדיבור (%1). זה לוקח כמה דקות, וההתקדמות מוצגת על המסך. בפעמים הבאות הכתוביות יתחילו מיד.", "The first time it runs, Ozen will download the speech model (%1). This takes a few minutes and shows on the screen. After that, it starts instantly.", args: ["\(modelSizeText)"]))
            case .speechPermission:
                Text(tr("בהפעלה הראשונה ייתכן ש־iOS יבקש אישור לזיהוי דיבור.", "The first time it runs, iOS may ask for permission to recognize speech."))
            case .homeComputer:
                Text(Self.pairedNote)
            case .none:
                EmptyView()
            }
            Text(tr("הכפתור למטה מפעיל את הכתוביות. בהצלחה, סבתא.", "The button below starts the captions. Good luck, Grandma."))
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack {
            if page < steps.count - 1 {
                // Side by side while both words fit whole. At the largest
                // text German's "Weiter" broke inside the word and
                // "Überspringen" took three lines, so there Next spans the
                // screen with Skip under it, as on Android.
                if pendingPermission == nil {
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            skipButton
                            Spacer()
                            nextButton(spanning: false)
                        }
                        VStack(spacing: 8) {
                            nextButton(spanning: true)
                            skipButton
                        }
                    }
                } else {
                    nextButton(spanning: true)
                }
            } else {
                Button {
                    finish()
                } label: {
                    Label(tr("התחלה", "Start"), systemImage: "captions.bubble.fill")
                        .frame(maxWidth: .infinity)
                }
                .ozenGlassButton(prominent: true)
                .controlSize(.large)
            }
        }
        .font(.title3.weight(.semibold))
    }

    /// On a phone in another language, Skip before the language page goes
    /// to it: the spoken language starts as Hebrew, and someone who skipped
    /// from the first page got their English or Arabic conversation as
    /// Hebrew-letter nonsense after downloading the Hebrew model. From the
    /// language page on, Skip ends the walkthrough.
    private var skipsToLanguage: Int? {
        guard let languagePage = steps.firstIndex(of: .language), page < languagePage,
              viewModel.settings.spokenLanguage != viewModel.uiLanguage else { return nil }
        return languagePage
    }

    private var skipButton: some View {
        Button {
            if let languagePage = skipsToLanguage {
                withAnimation(reduceMotion ? nil : .default) { page = languagePage }
            } else {
                finish()
            }
        } label: {
            // Bare text is a ~25 pt target beside the 50 pt Next
            // button, and a slip ends the walkthrough.
            Text(tr("דילוג", "Skip"))
                .fixedSize(horizontal: false, vertical: true)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .foregroundStyle(.secondary)
        .accessibilityIdentifier("onboardingSkipButton")
    }

    private func nextButton(spanning: Bool) -> some View {
        Button {
            if let pendingPermission {
                ask(pendingPermission)
            } else {
                withAnimation(reduceMotion ? nil : .default) { page += 1 }
            }
        } label: {
            Text(tr("הבא", "Next"))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minWidth: 120, maxWidth: spanning ? .infinity : nil)
        }
        // Before the glass button style, not after: applied on
        // the far side of .glassProminent, the identifier stopped
        // reaching XCUITest even though the button rendered and
        // worked fine -- unlike the caption screen's own buttons,
        // which use .buttonStyle(.plain) and never had the issue.
        .accessibilityIdentifier("onboardingNextButton")
        .ozenGlassButton(prominent: true)
        .controlSize(.large)
        .disabled(requesting)
    }

    private enum Permission { case microphone, notifications }

    /// App Review (guideline 5.1.1(iv), 2026-10-21): after the page that
    /// explains a permission, the person must always go on to iOS's own
    /// question, and the button to it must not read "Approve". So the
    /// microphone page has no button of its own: Next asks for the
    /// microphone, then (once it is allowed) for notifications, and moves
    /// on only after both were answered; Skip waits until then.
    private var pendingPermission: Permission? { pendingPermission(on: page) }

    private func pendingPermission(on index: Int) -> Permission? {
        guard steps.indices.contains(index), steps[index] == .microphone else { return nil }
        if microphone == nil { return .microphone }
        if microphone == .granted && notificationsAllowed == nil { return .notifications }
        return nil
    }

    private func ask(_ permission: Permission) {
        guard !requesting else { return }
        if Self.answersPermissionsForScreenshots {
            switch permission {
            case .microphone: microphone = .granted
            case .notifications: notificationsAllowed = true
            }
            return
        }
        requesting = true
        Task {
            switch permission {
            case .microphone: microphone = await viewModel.requestMicrophonePermission()
            case .notifications: notificationsAllowed = await AlertNotifier.shared.requestAuthorization()
            }
            requesting = false
        }
    }

    private func finish() {
        guard !finishing else { return }
        finishing = true
        Task {
            await viewModel.checkPhoneIfNeverChecked(modelPicked: pickedModel)
            withAnimation(reduceMotion ? nil : .default) { viewModel.completeOnboarding() }
        }
    }

    private static var pairedNote: String {
        tr("התחברתם בעזרת הקוד שסרקתם. הכתוביות מגיעות מהמחשב בבית.", "Connected with the code you scanned. Captions come from the computer at home.")
    }

    private var modelSizeText: String {
        WhisperModelCatalog.option(for: viewModel.settings.whisperModelVariant)?.sizeLabel ?? ByteSize.megabytes(500)
    }

    /// How much room to free before the chosen model fits, said up front
    /// rather than after the download has been started.
    private var modelStorageShortfall: Int? {
        guard let size = WhisperModelCatalog.option(for: viewModel.settings.whisperModelVariant)?.installMegabytes,
              !WhisperModelStore().isInstalled(viewModel.settings.whisperModelVariant)
        else { return nil }
        return StorageSpaceGate.shortfallMegabytes(downloadMegabytes: size, availableBytes: DeviceStorage.availableBytes())
    }

}

private struct OnboardingPage<Content: View>: View {
    let symbol: String
    let title: String
    /// A change to a new value scrolls the page to its end, where an
    /// answer has just appeared.
    var scrollsDownOn: String? = nil
    @ViewBuilder let content: Content

    // A fixed height only ever hid one line of the largest accessibility
    // text sizes; a longer page (namePage, with its extra sentence and
    // NameAlertForm) still had its last line's ascenders poke out above
    // the fade, straight into the dots. Tying both to the same text style
    // as the body content keeps the fade a full line tall at every size.
    @ScaledMetric(relativeTo: .title3) private var bottomFade: CGFloat = 40
    @ScaledMetric(relativeTo: .title3) private var bottomPadding: CGFloat = 48
    /// The dots sit 13 to 39 points above the page's bottom edge at every
    /// text size (measured on the English walkthrough at the default size,
    /// ui-screenshots 37568634144). The fade alone is still nearly clear
    /// there, and the setup page's last line showed straight through
    /// them, so the dots get a solid strip of their own under the fade.
    private static var dotsClearance: CGFloat { 46 }
    private static var pageEnd: String { "onboardingPageEnd" }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var arrived = false

    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        pageContent
                        Color.clear
                            .frame(height: 1)
                            .id(Self.pageEnd)
                    }
                }
                .onChange(of: scrollsDownOn) { _, now in
                    guard now != nil else { return }
                    withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(Self.pageEnd, anchor: .bottom) }
                }
            }
            // The page-style TabView draws its dots inside its own
            // bounds, over whatever content is there -- not in reserved
            // space a ScrollView could know to avoid. safeAreaInset
            // couldn't move that (see OnboardingView), so this fades
            // scrolled text to the background colour first instead,
            // the same fix that worked for the caption screen's status
            // bar collision.
            VStack(spacing: 0) {
                LinearGradient(colors: [Color(.systemBackground).opacity(0), Color(.systemBackground)], startPoint: .top, endPoint: .bottom)
                    .frame(height: bottomFade)
                Color(.systemBackground)
                    .frame(height: Self.dotsClearance)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private var pageContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            Image(systemName: symbol)
                .font(.system(size: 72, weight: .light))
                .foregroundStyle(.tint)
                // The page's picture gives one hop as the page arrives.
                .symbolEffect(.bounce, value: arrived)
                .onAppear { if !reduceMotion { arrived = true } }
                .frame(maxWidth: .infinity)
                .padding(.top, 32)
                .accessibilityHidden(true)
            Text(title)
                // Scales with the phone's text size, like everything
                // else here: the largest sizes are the ones she may use.
                .font(.largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.bottom, 8)
            content
                .font(.title3)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 28)
        .padding(.bottom, bottomPadding + Self.dotsClearance)
    }
}

private struct OnboardingRow: View {
    let symbol: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 32)
                .accessibilityHidden(true)
            Text(text)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct LanguageChoiceRow: View {
    let name: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
                Text(name)
                    .font(.title3.weight(selected ? .semibold : .regular))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 14)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color(.secondarySystemBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2)
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct EngineCard: View {
    let title: String
    let subtitle: String
    let symbol: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: selected ? "checkmark.circle.fill" : symbol)
                    .font(.title)
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    .frame(width: 36)
                    // "Selected" comes from the trait below; the icon's own
                    // name read out as "checkmark circle fill".
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                        .font(.title3.weight(.semibold))
                    Text(subtitle)
                        .font(.body)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 16)
                    .fill(Color(.secondarySystemBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2)
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
