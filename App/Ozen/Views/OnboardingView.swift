import SwiftUI
import UIKit
import OzenKit
import OzenPlatform

/// First launch and the walkthrough opened from Settings.
struct OnboardingView: View {
    @Bindable var viewModel: LiveCaptionViewModel
    @State private var page = 0
    @State private var microphone: AudioPermission?
    @State private var notificationReach: NotificationReach?
    @State private var requesting = false
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var phoneBodySize: Double = 17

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
    @State private var pickedLanguage = false
    @State private var storage: (request: StorageRequest, value: OnboardingModelStorage)?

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
                notificationReach = .off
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
        .safeAreaInset(edge: .bottom, spacing: 0) {
            footer
                .frame(maxWidth: 520)
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity)
                .background(Color(.systemBackground))
        }
        .disabled(finishing)
        .background(Color(.systemBackground))
        .onChange(of: phoneBodySize, initial: true) { _, size in
            viewModel.phoneBodySize = size
        }
        .task(id: storageRequest) { await checkModelStorage() }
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
        case .ready: return summary.title
        }
    }

    private func announce(page newPage: Int) {
        guard UIAccessibility.isVoiceOverRunning else { return }
        guard steps.indices.contains(newPage) else { return }
        let text = OnboardingPageAnnouncement.text(page: newPage, total: steps.count, title: title(of: steps[newPage]))
        let announcement = NSAttributedString(string: text, attributes: [.accessibilitySpeechQueueAnnouncement: true])
        UIAccessibility.post(notification: .announcement, argument: announcement)
    }

    // MARK: - Pages

    // TabView preloads adjacent pages. Animate only the selected illustration.
    private func walkthroughPage<Content: View>(
        _ step: Step, symbol: String? = nil, reveal: OnboardingReveal? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        OnboardingPage(
            symbol: symbol, title: title(of: step),
            active: steps.firstIndex(of: step) == page, reveal: reveal
        ) {
            content()
        }
    }

    private var welcomePage: some View {
        walkthroughPage(.welcome) {
            VStack(spacing: 8) {
                Text(tr("כתוביות בזמן אמת לכל שיחה.", "Live captions for conversation."))
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(OzenPalette.sky)
                Text(tr("מה שאומרים לידכם מופיע על המסך באותיות גדולות, תוך כדי הדיבור.", "What’s said near you appears on the screen, in large letters, as it’s spoken."))
                    .font(.body)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            CaptionSizeControl(viewModel: viewModel, identifier: "onboardingTextSize")
                .font(.body)
                .tint(OzenPalette.teal)
                .padding(12)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            if viewModel.settings.engine == .homeServer {
                Label(tr("הקול נשלח רק למחשב של המשפחה בבית, ורק בזמן שהכתוביות פועלות.", "The audio goes only to the family’s computer at home, and only while captions are on."), systemImage: "desktopcomputer")
                    .font(.body)
            } else if !viewModel.settings.audioLeavesPhone {
                Label(tr("כברירת מחדל, הכול קורה בתוך הטלפון.", "By default it all happens on the phone."), systemImage: "lock.shield")
                    .font(.body)
            }
        }
    }

    private var howItWorksPage: some View {
        walkthroughPage(.howItWorks, symbol: "text.bubble") {
            OnboardingRow(symbol: "mic.fill", text: tr("מניחים את הטלפון על השולחן, והכתוביות מופיעות מעצמן.", "Set the phone on the table, and the captions run on their own."))
            OnboardingRow(symbol: "person.2.fill", text: tr("האפליקציה מבדילה בין דוברים ויכולה ללמוד את השמות שלהם.", "The app tells speakers apart and can learn their names."))
            OnboardingRow(symbol: "bell.badge.fill", text: tr("היא מתריעה כשאומרים שמות שחשובים לכם, כשמצלצלים בדלת או כשיש אזעקה, ברטט שונה לכל אחד מהם.", "It alerts you to names that matter to you, and to a doorbell or alarm, with a different vibration for each."))
            OnboardingRow(symbol: "keyboard", text: tr("ואפשר גם להקליד תשובה, והטלפון יקריא אותה בקול.", "And you can type a reply, and the phone will speak it aloud."))
        }
    }

    /// Before the engine page, which then offers the model for it. Hebrew
    /// is chosen until she picks another.
    private var languagePage: some View {
        let selected = viewModel.settings.spokenLanguage
        return walkthroughPage(.language, symbol: "globe", reveal: languageNote.map { _ in .language(selected) }) {
            VStack(spacing: 8) {
                ForEach(UILanguage.allCases, id: \.self) { language in
                    VStack(alignment: .leading, spacing: 8) {
                        LanguageChoiceRow(name: language.spokenName, selected: selected == language) {
                            pickedLanguage = true
                            Task { await viewModel.setSpokenLanguage(language) }
                        }
                        if selected == language, let note = languageNote {
                            Text(note)
                                .font(.callout.weight(.medium))
                                .foregroundStyle(.readable(.orange))
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("spokenLanguageNote")
                                .padding(.bottom, 8)
                        }
                    }
                    .id(language)
                }
            }
            Text(tr("הכתוביות נכתבות בשפה הזו. אפשר לשנות אותה בכל רגע בהגדרות.", "The captions are written in this language. You can change it anytime in Settings."))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .sensoryFeedback(.selection, trigger: selected)
        .announcing(languageNote ?? "", whenTurningTrue: languageNote != nil)
    }

    private var languageNote: String? {
        SpokenLanguageNote.text(for: viewModel.settings.spokenLanguage)
    }

    private var enginePage: some View {
        walkthroughPage(.engine, symbol: "cpu") {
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
        .sensoryFeedback(.selection, trigger: viewModel.settings.engine)
    }

    private var modelPage: some View {
        walkthroughPage(.model, symbol: "square.stack.3d.up") {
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
        microphone.map { "\($0)-\(String(describing: notificationReach))" }
    }

    private var microphonePage: some View {
        walkthroughPage(.microphone, symbol: "mic.fill", reveal: permissionAnswers.map(OnboardingReveal.permission)) {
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
                if let notificationReach {
                    Label(OnboardingNotificationAdvice.message(notificationReach), systemImage: notificationReach == .full ? "checkmark.circle.fill" : "bell.slash")
                        .foregroundStyle(.readable(notificationReach == .full ? .green : .secondary))
                        .accessibilityIdentifier("onboardingNotificationsAnswered")
                    if OnboardingNotificationAdvice.showsSettingsButton(allowed: notificationReach == .full) {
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
        .announcingEachChange(of: notificationReach.map(OnboardingNotificationAdvice.message))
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
            let current = await AlertNotifier.shared.reach()
            notificationReach = OnboardingNotificationAdvice.statusOnReturn(
                current: current,
                known: notificationReach,
                fixtureForcesDenial: Self.forcesNotificationDenial
            )
        }
    }

    /// The alert for her name only works once someone has typed the name
    /// in, and the screen for that is three levels deep in Settings; here
    /// it's asked for while the family member setting the phone up is
    /// still holding it.
    private var namePage: some View {
        walkthroughPage(.name, symbol: "bell.and.waves.left.and.right") {
            Text(tr("כשמישהו אומר את השם שלכם, הטלפון רוטט והשורה מסומנת, גם כשלא מסתכלים על המסך.", "When someone says your name, the phone vibrates and the line is highlighted, even when no one is looking at the screen."))
            NameAlertForm(viewModel: viewModel)
            Text(tr("אפשר להוסיף עוד מילים או למחוק מילים בהגדרות ← התראות ← מילים חשובות.", "More words can be added or removed in Settings → Alerts → Important words."))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var summary: OnboardingSummary {
        let note = viewModel.settings.engine.firstRunNote
        return OnboardingSummary(microphone: microphone.map { $0 == .granted }, note: note, modelInstalled: currentStorage?.installed)
    }

    private var readyPage: some View {
        let current = summary
        return walkthroughPage(.ready, symbol: current.symbol) {
            if current.heading == .microphoneDenied {
                Text(tr("בלי מיקרופון אין כתוביות. אפשר לאשר גישה למיקרופון בהגדרות הטלפון.", "Without a microphone there are no captions. You can allow microphone access in the phone’s Settings."))
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                } label: {
                    Label(tr("פתיחת הגדרות הטלפון", "Open phone settings"), systemImage: "gear")
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                }
                .ozenGlassButton()
                .controlSize(.large)
            }
            summaryRows(current)
            switch viewModel.settings.engine.firstRunNote {
            case .modelDownload:
                if current.needsDownload {
                    Text(tr("זה עשוי לקחת כמה דקות", "It can take a few minutes") + " · " + tr("השאירו את האפליקציה פתוחה", "Leave the app open"))
                    if !viewModel.settings.allowCellularModelDownload {
                        Text(tr("ההורדה דורשת Wi‑Fi. אפשר לאשר הורדה גם בחבילת הגלישה בהגדרות.", "The download needs Wi‑Fi. Downloads on mobile data can be allowed in Settings."))
                            .font(.body)
                            .foregroundStyle(.secondary)
                    }
                }
            case .speechPermission:
                Text(tr("בהפעלה הראשונה ייתכן ש־iOS יבקש אישור לזיהוי דיבור.", "The first time it runs, iOS may ask for permission to recognize speech."))
            case .homeComputer:
                Text(Self.pairedNote)
            case .none:
                EmptyView()
            }
        }
        .task(id: scenePhase) {
            guard scenePhase == .active, page == steps.count - 1, microphone == .denied else { return }
            microphone = await viewModel.requestMicrophonePermission()
        }
    }

    private func summaryRows(_ current: OnboardingSummary) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            OnboardingSummaryRow(symbol: "globe", label: tr("שפת הדיבור", "Spoken language"), value: viewModel.settings.spokenLanguage.spokenName)
            if viewModel.settings.engine.firstRunNote == .modelDownload,
               let option = WhisperModelCatalog.option(for: viewModel.settings.whisperModelVariant) {
                Divider()
                OnboardingSummaryRow(
                    symbol: "waveform",
                    label: tr("מודל הדיבור", "The speech model"),
                    value: option.displayName,
                    detail: currentStorage?.detail,
                    downloadOnStart: current.needsDownload
                )
            }
            if microphone == .granted {
                Divider()
                OnboardingSummaryRow(symbol: "mic.fill", label: tr("מיקרופון", "Microphone"), value: tr("המיקרופון מאושר", "Microphone approved"))
            }
        }
        .padding(16)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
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
                    Label(microphone == .denied ? tr("סיום", "Done") : tr("התחלה", "Start"), systemImage: microphone == .denied ? "checkmark" : "captions.bubble.fill")
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                }
                .accessibilityIdentifier("onboardingFinishButton")
                .ozenGlassButton(prominent: true)
                .tint(OzenPalette.skyFill)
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

    private var languageOnSkip: UILanguage? {
        guard let languagePage = steps.firstIndex(of: .language) else { return nil }
        return viewModel.settings.spokenLanguageOnSkip(
            preferredLanguages: Locale.preferredLanguages, pickedByHand: pickedLanguage,
            pastTheQuestion: page > languagePage, ranBefore: viewModel.walkthroughRanBefore
        )
    }

    private var skipButton: some View {
        Button {
            let language = languageOnSkip
            if let languagePage = skipsToLanguage {
                if let language { Task { await viewModel.setSpokenLanguage(language) } }
                withAnimation(reduceMotion ? nil : .default) { page = languagePage }
            } else {
                finish(speaking: language)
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
        .tint(OzenPalette.skyFill)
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
        if microphone == .granted && notificationReach == nil { return .notifications }
        return nil
    }

    private func ask(_ permission: Permission) {
        guard !requesting else { return }
        if Self.answersPermissionsForScreenshots {
            switch permission {
            case .microphone: microphone = .granted
            case .notifications: notificationReach = .full
            }
            return
        }
        requesting = true
        Task {
            switch permission {
            case .microphone: microphone = await viewModel.requestMicrophonePermission()
            case .notifications:
                _ = await AlertNotifier.shared.requestAuthorization()
                let current = await AlertNotifier.shared.reach()
                notificationReach = current == .notAsked ? .off : current
            }
            requesting = false
        }
    }

    private func finish(speaking language: UILanguage? = nil) {
        guard !finishing else { return }
        finishing = true
        Task {
            if let language { await viewModel.setSpokenLanguage(language) }
            await viewModel.checkPhoneIfNeverChecked(modelPicked: pickedModel)
            withAnimation(reduceMotion ? nil : .default) {
                viewModel.completeOnboarding(microphoneDenied: microphone == .denied)
            }
        }
    }

    private static var pairedNote: String {
        tr("התחברתם בעזרת הקוד שסרקתם. הכתוביות מגיעות מהמחשב בבית.", "Connected with the code you scanned. Captions come from the computer at home.")
    }

    private var modelSizeText: String {
        WhisperModelCatalog.option(for: viewModel.settings.whisperModelVariant)?.sizeLabel ?? ByteSize.megabytes(500)
    }

    private struct StorageRequest: Equatable {
        let variant: String
        let showingSummary: Bool
        let downloads: FailedModelDownloads
    }

    // Settings downloads can finish during a repeat walkthrough. Recheck
    // when they change and when the final page comes into view.
    private var storageRequest: StorageRequest? {
        guard scenePhase == .active, viewModel.settings.engine == .whisperKit else { return nil }
        return StorageRequest(
            variant: viewModel.settings.whisperModelVariant, showingSummary: page == steps.count - 1,
            downloads: viewModel.failedModelDownloads
        )
    }

    private var currentStorage: OnboardingModelStorage? {
        guard let storage, let request = storageRequest, request.variant == storage.request.variant else { return nil }
        // Keep a confirmed installation for the page-title announcement,
        // but never promise a download until the new check finishes.
        return storage.value.installed || request == storage.request ? storage.value : nil
    }

    private var modelStorageShortfall: Int? { currentStorage?.shortfall }

    private func checkModelStorage() async {
        guard let request = storageRequest else {
            storage = nil
            return
        }
        let variant = request.variant
        let result = await Task.detached(priority: .userInitiated) { () -> (installed: Bool, bytes: Int64, free: Int64?) in
            let store = WhisperModelStore()
            if store.isInstalled(variant) { return (true, 0, nil) }
            return (false, store.sizeOnDisk(of: variant), DeviceStorage.availableBytes())
        }.value
        guard !Task.isCancelled, storageRequest == request else { return }
        storage = (request, OnboardingModelStorage(
            variant: variant, installed: result.installed, onDiskBytes: result.bytes, availableBytes: result.free
        ))
    }
}

struct OnboardingModelStorage {
    let installed: Bool
    let shortfall: Int?
    private let downloadMegabytes: Int?

    init(variant: String, installed: Bool, onDiskBytes: Int64, availableBytes: Int64?) {
        self.installed = installed
        guard !installed, let option = WhisperModelCatalog.option(for: variant) else {
            shortfall = nil
            downloadMegabytes = nil
            return
        }
        downloadMegabytes = option.remainingDownloadMegabytes(onDiskBytes: onDiskBytes)
        shortfall = StorageSpaceGate.shortfallMegabytes(
            downloadMegabytes: option.remainingInstallMegabytes(onDiskBytes: onDiskBytes),
            availableBytes: availableBytes
        )
    }

    var detail: String? {
        if installed { return tr("כבר בטלפון", "Already on the phone") }
        guard let downloadMegabytes else { return nil }
        let size = ByteSize.text(Int64(downloadMegabytes) * StorageSpaceGate.bytesPerMegabyte)
        return tr("הורדה של %1", "Download of %1", args: ["\(size)"])
    }
}

private extension OnboardingSummary {
    var title: String {
        switch heading {
        case .microphoneDenied: tr("אין גישה למיקרופון", "No microphone access")
        case .pending: tr("כמעט מוכנים", "Almost ready")
        case .ready: tr("הכול מוכן", "Ready")
        }
    }

    var symbol: String {
        switch heading {
        case .microphoneDenied: "mic.slash"
        case .pending: "captions.bubble"
        case .ready: "checkmark.seal"
        }
    }
}

private struct OnboardingSummaryRow: View {
    let symbol: String
    let label: String
    let value: String
    var detail: String? = nil
    var downloadOnStart = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            if !dynamicTypeSize.isAccessibilitySize {
                Image(systemName: symbol)
                    .font(.system(size: 23, weight: .medium))
                    .foregroundStyle(.tint)
                    .frame(width: 28)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(label).font(.subheadline).foregroundStyle(.secondary)
                Text(value).font(.headline)
                if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
                if downloadOnStart {
                    Text(tr("נבחר · יירד כשהכתוביות יופעלו", "Selected · downloads when captions start"))
                        .font(.subheadline)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

private enum OnboardingReveal: Equatable {
    case permission(String)
    case language(UILanguage)
}

private struct OnboardingPage<Content: View>: View {
    let symbol: String?
    let title: String
    let active: Bool
    var reveal: OnboardingReveal? = nil
    @ViewBuilder let content: Content

    // TabView draws the dots 13 to 39 points above its bottom edge
    // (ui-screenshots 37568634144). Keep the scroll viewport above them
    // so a revealed answer or control is fully visible and tappable.
    private static var dotsClearance: CGFloat { 46 }
    private static var pageEnd: String { "onboardingPageEnd" }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var compact: Bool { verticalSizeClass == .compact || dynamicTypeSize.isAccessibilitySize }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    pageContent
                    Color.clear
                        .frame(height: 1)
                        .id(Self.pageEnd)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .padding(.bottom, Self.dotsClearance)
            .onChange(of: reveal) { _, target in
                guard let target else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                    switch target {
                    case .permission: proxy.scrollTo(Self.pageEnd, anchor: .bottom)
                    case .language(let language): proxy.scrollTo(language, anchor: compact ? .top : nil)
                    }
                }
            }
        }
    }

    private var pageContent: some View {
        VStack(alignment: .leading, spacing: compact ? 12 : 16) {
            VStack(spacing: 10) {
                if verticalSizeClass != .compact && dynamicTypeSize < .accessibility3 {
                    OnboardingIllustration(symbol: symbol, active: active, compact: compact)
                }
                Text(title)
                    .font(.largeTitle.bold())
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, compact ? 10 : 20)
            content
                .font(.title3)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: 520)
        .padding(.horizontal, compact ? 16 : 20)
        .padding(.bottom, 16)
    }
}

private struct OnboardingIllustration: View {
    let symbol: String?
    let active: Bool
    let compact: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var appeared = false

    private var settled: Bool { reduceMotion || (appeared && active) }
    private var diameter: CGFloat { compact ? 48 : (symbol == nil ? 80 : 64) }
    private var solid: Bool { reduceTransparency || contrast == .increased }
    private var ink: Color { solid ? Color(.systemBackground) : .white }

    @ViewBuilder private var badge: some View {
        if solid {
            Circle().fill(.primary)
        } else {
            Circle()
                .fill(LinearGradient(
                    colors: [OzenPalette.skyFill, OzenPalette.tealFill],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ))
                .shadow(color: OzenPalette.skyFill.opacity(0.22), radius: 8, y: 4)
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            if symbol == nil { wave(OzenPalette.sky).scaleEffect(x: -1, y: 1) }
            badge
                .frame(width: diameter, height: diameter)
                .overlay {
                    if let symbol {
                        Image(systemName: symbol)
                            .font(.system(size: diameter * 0.45, weight: .medium))
                            .foregroundStyle(ink)
                    } else {
                        logo
                    }
                }
                .scaleEffect(settled ? 1 : 0.84)
                .animation(reduceMotion ? nil : .spring(duration: 0.46, bounce: 0.18), value: settled)
            if symbol == nil { wave(OzenPalette.teal) }
        }
        .environment(\.layoutDirection, .leftToRight)
        .onAppear { appeared = true }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func wave(_ color: Color) -> some View {
        let heights: [CGFloat] = [10, 24, 40, 18, 30, 8]
        return HStack(spacing: 4) {
            ForEach(heights.indices, id: \.self) { index in
                Capsule()
                    .fill(solid ? Color.primary : color)
                    .frame(width: 4, height: heights[index] * diameter / 80)
                    .opacity(solid ? 1 : 0.9 - 0.12 * Double(index))
                    .scaleEffect(x: 1, y: settled ? 1 : 0.2)
                    .animation(reduceMotion ? nil : .spring(duration: 0.4, bounce: 0.22)
                        .delay(0.035 * Double(index)), value: settled)
            }
        }
    }

    // Match the ear and two caption strokes in docs/assets/icon.svg.
    private var logo: some View {
        let scale = diameter / 1024
        let ear = Path { path in
            path.move(to: CGPoint(x: 352, y: 470))
            path.addCurve(to: CGPoint(x: 530, y: 236), control1: CGPoint(x: 352, y: 330), control2: CGPoint(x: 430, y: 236))
            path.addCurve(to: CGPoint(x: 700, y: 420), control1: CGPoint(x: 640, y: 236), control2: CGPoint(x: 700, y: 322))
            path.addCurve(to: CGPoint(x: 610, y: 620), control1: CGPoint(x: 700, y: 520), control2: CGPoint(x: 640, y: 560))
            path.addCurve(to: CGPoint(x: 500, y: 778), control1: CGPoint(x: 585, y: 670), control2: CGPoint(x: 590, y: 760))
            path.addCurve(to: CGPoint(x: 386, y: 720), control1: CGPoint(x: 440, y: 790), control2: CGPoint(x: 400, y: 760))
        }.applying(CGAffineTransform(scaleX: scale, y: scale))
        return ZStack {
            ear.stroke(solid ? ink : Color(red: 1, green: 0.792, blue: 0.157),
                       style: StrokeStyle(lineWidth: 66 * scale, lineCap: .round))
            VStack(alignment: .leading, spacing: 54 * scale) {
                Capsule().frame(width: 180 * scale, height: 48 * scale)
                Capsule().frame(width: 136 * scale, height: 48 * scale)
            }
            .foregroundStyle(solid ? ink : Color(red: 1, green: 0.973, blue: 0.902))
            .scaleEffect(x: settled ? 1 : 0, y: 1, anchor: .leading)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2).delay(0.22), value: settled)
            .position(x: 534 * scale, y: 461 * scale)
        }
        .frame(width: diameter, height: diameter)
    }
}

private struct OnboardingRow: View {
    let symbol: String
    let text: String
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            if !dynamicTypeSize.isAccessibilitySize {
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(.tint)
                    .frame(width: 30)
                    .accessibilityHidden(true)
            }
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct OnboardingChoiceMark: View {
    let selected: Bool
    var symbol = "circle"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: selected ? "checkmark.circle.fill" : symbol)
            .font(.system(size: 23))
            .foregroundStyle(selected ? OzenPalette.teal : Color.secondary)
            .frame(width: 28)
            .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: selected)
            .accessibilityHidden(true)
    }
}

private struct LanguageChoiceRow: View {
    let name: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                OnboardingChoiceMark(selected: selected)
                Text(name)
                    .font(.title3.weight(selected ? .semibold : .regular))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 14)
            .frame(minHeight: 48)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color(.secondarySystemBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(selected ? OzenPalette.teal : .clear, lineWidth: 2)
            )
            .contentShape(Rectangle())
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
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    OnboardingChoiceMark(selected: selected, symbol: symbol)
                    Text(title)
                        .font(.title3.weight(.semibold))
                }
                Text(subtitle)
                    .font(.body)
                    .foregroundStyle(.readable(.secondary))
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 16)
                    .fill(Color(.secondarySystemBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(selected ? OzenPalette.teal : .clear, lineWidth: 2)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
