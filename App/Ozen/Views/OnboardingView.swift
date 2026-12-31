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

    private enum Step: CaseIterable, Identifiable {
        case welcome, size, language, engine, model, microphone, ready, name
        var id: Self { self }
    }

    @State private var detail: Step?
    @State private var showingHelp = false
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.verticalSizeClass) private var vertical
    @ScaledMetric(relativeTo: .largeTitle) private var headline = 36.0
    @ScaledMetric private var bodySize = 19.0

    private var screens: [Step] {
        Step.allCases.filter { $0 != .model || viewModel.settings.engine == .whisperKit }
    }

    private var steps: [Step] {
        screens.filter { $0 != .model && $0 != .name }
    }

    /// Shown again from Settings, the model in use is one the person
    /// already chose: the model page used to put the recommended one back
    /// without a word as it opened.
    @State private var pickedModel: Bool
    @State private var finishing = false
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
        .tabViewStyle(.page(indexDisplayMode: .never))
        .accessibilityIdentifier("onboardingScreen")
        #if DEBUG
        .task {
            if Self.forcesNotificationDenial {
                microphone = .granted
                notificationReach = .off
            }
        }
        #endif
        .safeAreaInset(edge: .top, spacing: 0) { navigation }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            footer
                .frame(maxWidth: 580)
                .padding(.horizontal, 20)
                .padding(.top, vertical == .compact ? 4 : 10)
                .padding(.bottom, 10)
                .frame(maxWidth: .infinity)
                .background(OzenPalette.page)
        }
        .disabled(finishing)
        .foregroundStyle(OzenPalette.ink)
        .tint(OzenPalette.teal)
        .background(OzenPalette.page)
        .sheet(isPresented: $showingHelp) {
            panel { howItWorksPage }
                .alertOverlay(for: viewModel)
        }
        .sheet(item: $detail) { step in
            panel { pageView(for: step) }
                .alertOverlay(for: viewModel)
        }
        .onChange(of: phoneBodySize, initial: true) { _, size in
            viewModel.phoneBodySize = size
        }
        .task(id: storageRequest) { await checkModelStorage() }
        // Only the caption screen carries out Siri and Shortcut requests.
        // One made during these pages would otherwise wait and happen when
        // the walkthrough ends, long after it was asked: a sentence said out loud
        // out of nowhere, or captions that don't start.
        .task(id: PendingAppAction.shared.serial) {
            PendingAppAction.shared.discardAll()
        }
        // Several pages to read, a permission to grant, a name to type: long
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
        case .size: OnboardingSize(viewModel: viewModel, question: title(of: .size)).frame(maxWidth: 620)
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
        case .welcome: return tr("רואים כל מילה", "See every word")
        case .size: return tr("באיזה גודל נוח לקרוא?", "Which size is comfortable to read?")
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

    private func panel<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            content()
            Button(tr("סיום", "Done")) {
                detail = nil
                showingHelp = false
            }
            .accessibilityIdentifier("onboardingDetailDone")
            .buttonStyle(OnboardingPrimary())
            .padding(20)
        }
        .foregroundStyle(OzenPalette.ink)
        .tint(OzenPalette.teal)
        .background(OzenPalette.page)
        .presentationDragIndicator(.visible)
    }

    private func walkthroughPage<Content: View>(
        _ step: Step, reveal: OnboardingReveal? = nil, @ViewBuilder content: () -> Content
    ) -> some View {
        OnboardingPage(title: title(of: step), reveal: reveal, content: content)
    }

    private var splitWelcome: Bool { vertical == .compact && !type.isAccessibilitySize && !reduceMotion }

    @ViewBuilder private var welcomePage: some View {
        if splitWelcome {
            HStack(spacing: 0) {
                ScrollView {
                    intro.padding(.vertical, 8)
                }
                demo.clipShape(.rect(cornerRadius: 28, style: .continuous))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        } else {
            GeometryReader { geometry in
                ScrollView {
                    VStack(spacing: 0) {
                        demo.frame(minHeight: 210)
                        intro.padding(.top, 26).padding(.bottom, 14)
                    }
                    .frame(minHeight: geometry.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
    }

    private var demo: some View {
        OnboardingDemo(active: page == 0 && scenePhase == .active && !showingHelp) {
            showingHelp = true
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title(of: .welcome))
                .font(.system(size: headline, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            Text(tr("מה שאומרים לידכם מופיע על המסך באותיות גדולות, תוך כדי הדיבור.", "What’s said near you appears on the screen, in large letters, as it’s spoken."))
                .font(.system(size: bodySize))
                .foregroundStyle(OzenPalette.soft)
                .lineSpacing(3)
            privacy
                .font(.subheadline.weight(.medium))
                .foregroundStyle(OzenPalette.teal)
                .padding(.top, 4)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: 580, alignment: .leading)
        .padding(.horizontal, 20)
    }

    @ViewBuilder private var privacy: some View {
        if viewModel.settings.engine == .homeServer {
            Label(tr("הקול נשלח רק למחשב של המשפחה בבית, ורק בזמן שהכתוביות פועלות.", "The audio goes only to the family’s computer at home, and only while captions are on."), systemImage: "desktopcomputer")
        } else if !viewModel.settings.audioLeavesPhone {
            Label(tr("כברירת מחדל, הכול קורה בתוך הטלפון.", "By default it all happens on the phone."), systemImage: "lock.fill")
        }
    }

    private var howItWorksPage: some View {
        OnboardingPage(title: tr("איך זה עובד", "How it works")) {
            Text(tr("אוזן", "Ozen")).font(.title2.bold())
            Text(tr("כתוביות בזמן אמת לכל שיחה.", "Live captions for conversation."))
            OnboardingRow(symbol: "mic.fill", text: tr("מניחים את הטלפון על השולחן, והכתוביות מופיעות מעצמן.", "Set the phone on the table, and the captions run on their own."))
            OnboardingRow(symbol: "person.2.fill", text: tr("האפליקציה מבדילה בין דוברים ויכולה ללמוד את השמות שלהם.", "The app tells speakers apart and can learn their names."))
            OnboardingRow(symbol: "bell.badge.fill", text: tr("היא מתריעה כשאומרים שמות שחשובים לכם, כשמצלצלים בדלת או כשיש אזעקה, ברטט שונה לכל אחד מהם.", "It alerts you to names that matter to you, and to a doorbell or alarm, with a different vibration for each."))
            OnboardingRow(symbol: "keyboard", text: tr("ואפשר גם להקליד תשובה, והטלפון יקריא אותה בקול.", "And you can type a reply, and the phone will speak it aloud."))
        }
    }

    /// Before the engine page, which then offers the model for it. Hebrew
    /// is chosen until another language is selected.
    private var languagePage: some View {
        let selected = viewModel.settings.spokenLanguage
        return walkthroughPage(.language, reveal: languageNote.map { _ in .language(selected) }) {
            VStack(spacing: 0) {
                ForEach(UILanguage.allCases, id: \.self) { language in
                    VStack(alignment: .leading, spacing: 8) {
                        LanguageChoiceRow(name: language.spokenName, selected: selected == language) {
                            Task { await viewModel.setSpokenLanguage(language) }
                        }
                        if selected == language, let note = languageNote {
                            Text(note)
                                .font(.callout.weight(.medium))
                                .foregroundStyle(.readable(.orange))
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("spokenLanguageNote")
                                .padding(.horizontal, 18)
                                .padding(.bottom, 12)
                        }
                    }
                    .id(language)
                    if language != UILanguage.allCases.last {
                        OzenPalette.line.frame(height: 1).padding(.leading, 18)
                    }
                }
            }
            .background(OzenPalette.card, in: .rect(cornerRadius: 22, style: .continuous))
            Text(tr("הכתוביות נכתבות בשפה הזו. אפשר לשנות אותה בכל רגע בהגדרות.", "The captions are written in this language. You can change it anytime in Settings."))
                .font(.footnote)
                .foregroundStyle(OzenPalette.soft)
        }
        .sensoryFeedback(.selection, trigger: selected)
        .announcing(languageNote ?? "", whenTurningTrue: languageNote != nil)
    }

    private var languageNote: String? {
        SpokenLanguageNote.text(for: viewModel.settings.spokenLanguage)
    }

    private var enginePage: some View {
        walkthroughPage(.engine) {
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
            if screens.contains(.model) {
                detailButton(.model, id: "onboardingModelChoice")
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
                .foregroundStyle(OzenPalette.soft)
        }
        .sensoryFeedback(.selection, trigger: viewModel.settings.engine)
        .task(id: "\(viewModel.settings.spokenLanguage)-\(viewModel.settings.engine)") {
            if screens.contains(.model) { await checkPhone() }
        }
    }

    private var modelPage: some View {
        walkthroughPage(.model) {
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
            .buttonStyle(OnboardingSecondary())
            .controlSize(.large)
            .accessibilityIdentifier("onboardingModelTestPhone")
            Button {
                pickedModel = false
                Task { await viewModel.setWhisperModel(viewModel.settings.recommendedWhisperVariant) }
                detail = nil
            } label: {
                Label(PhoneModelLanguage.keepModelTitle(for: viewModel.settings.recommendedWhisperVariant, language: viewModel.settings.spokenLanguage), systemImage: "checkmark")
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .buttonStyle(OnboardingSecondary())
            .controlSize(.large)
            .accessibilityIdentifier("onboardingModelKeepRecommended")
        }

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
        walkthroughPage(.microphone, reveal: permissionAnswers.map(OnboardingReveal.permission)) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "mic.fill")
                    .font(.title3)
                    .foregroundStyle(OzenPalette.teal)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 10) {
                    Text(tr("כדי להציג כתוביות לשיחה, אוזן צריכה להאזין דרך המיקרופון.", "To caption the conversation, Ozen needs to listen through the microphone."))
                    if !viewModel.settings.audioLeavesPhone {
                        Text(tr("הקול לא יוצא מהטלפון, ולא נשמר אלא אם מסמנים בעיה.", "The sound doesn’t leave the phone, and it isn’t kept unless you mark a problem."))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(18)
            .background(OzenPalette.card, in: .rect(cornerRadius: 22, style: .continuous))
            switch microphone {
            case .granted:
                Label(tr("המיקרופון מאושר", "Microphone approved"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(OzenPalette.teal)
                    .font(.title3.weight(.semibold))
                    .accessibilityIdentifier("onboardingMicrophoneApproved")
                Text(tr("ועוד דבר אחד: כשהטלפון בכיס או נעול, אוזן יכולה להודיע לכם על צלצול בדלת, על אזעקה או על קריאה בשמכם.", "One more thing: when the phone is in a pocket or locked, Ozen can notify you about a doorbell, an alarm, or your name."))
                if let notificationReach {
                    Label(OnboardingNotificationAdvice.message(notificationReach), systemImage: notificationReach == .full ? "checkmark.circle.fill" : "bell.slash")
                        .foregroundStyle(notificationReach == .full ? OzenPalette.teal : OzenPalette.soft)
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
                        .buttonStyle(OnboardingSecondary())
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
                    .buttonStyle(OnboardingSecondary())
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
        // than leave this page stuck showing "blocked" after someone just
        // fixed it. Asking again is safe once denied -- iOS answers with
        // the current status instead of showing the system prompt again.
        .task(id: "\(scenePhase)-\(String(describing: microphone))") {
            guard scenePhase == .active else { return }
            if microphone == .denied {
                microphone = await viewModel.requestMicrophonePermission()
            }
            guard microphone == .granted else { return }
            // A check still waiting when Next got an answer reads "never
            // asked" and would erase it, bringing the question back.
            let current = await AlertNotifier.shared.reach()
            notificationReach = OnboardingNotificationAdvice.statusOnReturn(
                current: current,
                known: notificationReach,
                fixtureForcesDenial: Self.forcesNotificationDenial
            )
        }
    }

    /// The name alert only works once someone has typed the name
    /// in, and the screen for that is three levels deep in Settings; here
    /// it's asked for while the family member setting the phone up is
    /// still holding it.
    private var namePage: some View {
        walkthroughPage(.name) {
            Text(tr("כשמישהו אומר את השם שלכם, הטלפון רוטט והשורה מסומנת, גם כשלא מסתכלים על המסך.", "When someone says your name, the phone vibrates and the line is highlighted, even when no one is looking at the screen."))
            NameAlertForm(viewModel: viewModel)
            Text(tr("אפשר להוסיף עוד מילים או למחוק מילים בהגדרות ← התראות ← מילים חשובות.", "More words can be added or removed in Settings → Alerts → Important words."))
                .font(.footnote)
                .foregroundStyle(OzenPalette.soft)
        }
    }

    private var summary: OnboardingSummary {
        let note = viewModel.settings.engine.firstRunNote
        return OnboardingSummary(microphone: microphone.map { $0 == .granted }, note: note, modelInstalled: currentStorage?.installed)
    }

    private var readyPage: some View {
        let current = summary
        return walkthroughPage(.ready) {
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
                .buttonStyle(OnboardingSecondary())
                .controlSize(.large)
            }
            detailButton(.name, id: "onboardingName")
            summaryRows(current)
            switch viewModel.settings.engine.firstRunNote {
            case .modelDownload:
                if current.needsDownload {
                    Text(tr("זה עשוי לקחת כמה דקות", "It can take a few minutes") + " · " + tr("השאירו את האפליקציה פתוחה", "Leave the app open"))
                    if !viewModel.settings.allowCellularModelDownload {
                        Text(tr("ההורדה דורשת Wi‑Fi. אפשר לאשר הורדה גם בחבילת הגלישה בהגדרות.", "The download needs Wi‑Fi. Downloads on mobile data can be allowed in Settings."))
                            .font(.body)
                            .foregroundStyle(OzenPalette.soft)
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
        .background(OzenPalette.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    // MARK: - Footer

    private func detailButton(_ step: Step, id: String) -> some View {
        Button { detail = step } label: {
            HStack {
                Text(title(of: step))
                Spacer()
                Image(systemName: "chevron.forward").accessibilityHidden(true)
            }
        }
        .accessibilityIdentifier(id)
        .buttonStyle(OnboardingSecondary())
    }

    private var navigation: some View {
        VStack(spacing: 6) {
            navigationRow
            if type.isAccessibilitySize && page != 0 { progress }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: 584)
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity)
        .background(page == 0 && !splitWelcome ? Color.black : OzenPalette.page)
    }

    private var navigationRow: some View {
        HStack(spacing: type.isAccessibilitySize ? 4 : 16) {
            if page == 0 {
                Spacer(minLength: 0)
            } else {
                Button {
                    withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) { page -= 1 }
                } label: {
                    Image(systemName: "chevron.backward")
                        .font(.title3.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(tr("חזרה", "Back"))
                .accessibilityIdentifier("onboardingBack")
                if type.isAccessibilitySize { Spacer(minLength: 0) } else { progress }
            }
            if pendingPermission == nil && page < steps.count - 1 {
                skipButton.layoutPriority(1)
            }
        }
    }

    private var progress: some View {
        HStack(spacing: 6) {
            ForEach(1..<steps.count, id: \.self) { index in
                Capsule().fill(index <= page ? OzenPalette.teal : OzenPalette.line).frame(height: 4)
            }
        }
        .frame(minWidth: 48)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(OnboardingPageAnnouncement.text(page: page, total: steps.count, title: title(of: steps[page])))
        .accessibilityIdentifier("onboardingProgress")
    }

    @ViewBuilder private var footer: some View {
        if page == steps.count - 1 {
            Button(microphone == .denied ? tr("סיום", "Done") : tr("התחלה", "Start"), action: finish)
                .accessibilityIdentifier("onboardingFinishButton")
                .buttonStyle(OnboardingPrimary())
        } else {
            Button {
                if let pendingPermission {
                    ask(pendingPermission)
                } else {
                    withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) { page += 1 }
                }
            } label: {
                Text(page == 0 ? tr("התחלה", "Start") : tr("הבא", "Next"))
            }
            .accessibilityIdentifier("onboardingNextButton")
            .buttonStyle(OnboardingPrimary())
            .disabled(requesting)
        }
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
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) { page = languagePage }
            } else {
                finish()
            }
        } label: {
            let label = Text(tr("דילוג", "Skip"))
            ViewThatFits(in: .horizontal) {
                label.fixedSize()
                label.font(.footnote.weight(.medium)).fixedSize(horizontal: false, vertical: true)
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .font(.body.weight(.medium))
        .foregroundStyle(page == 0 && !splitWelcome ? Color.white : OzenPalette.soft)
        .accessibilityIdentifier("onboardingSkipButton")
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

    private func finish() {
        guard !finishing else { return }
        finishing = true
        Task {
            await viewModel.checkPhoneIfNeverChecked(modelPicked: pickedModel)
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) {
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
                Text(label).font(.subheadline).foregroundStyle(OzenPalette.soft)
                Text(value).font(.headline)
                if let detail { Text(detail).font(.subheadline).foregroundStyle(OzenPalette.soft) }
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
    let title: String
    var reveal: OnboardingReveal? = nil
    @ViewBuilder let content: Content
    @ScaledMetric(relativeTo: .largeTitle) private var heading = 32.0
    @ScaledMetric private var bodySize = 18.0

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
            .scrollBounceBehavior(.basedOnSize)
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
            Text(title)
                .font(.system(size: heading, weight: .bold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, compact ? 10 : 22)
            content
                .font(.system(size: bodySize))
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: 580)
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
    }
}

private struct OnboardingPrimary: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    @ScaledMetric private var size = 19.0

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(scheme == .dark ? Color.black : .white)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 58)
            .background(scheme == .dark ? OzenPalette.teal : OzenPalette.tealFill, in: .rect(cornerRadius: 18, style: .continuous))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

private struct OnboardingSecondary: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(OzenPalette.teal)
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(OzenPalette.card, in: .rect(cornerRadius: 18, style: .continuous))
            .opacity(configuration.isPressed ? 0.7 : 1)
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
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: selected)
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
            .frame(minHeight: 56)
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
                    .foregroundStyle(OzenPalette.soft)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(OzenPalette.card, in: .rect(cornerRadius: 22, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
