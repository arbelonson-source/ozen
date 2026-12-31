import SwiftUI
import UniformTypeIdentifiers
import UIKit
import AppIntents
import OzenKit
import OzenPlatform

struct SettingsView: View {
    /// A place to open scrolled to, instead of the top.
    enum Focus: Hashable {
        case homeServerBackup

        var page: SettingsSection {
            switch self {
            case .homeServerBackup: .engine
            }
        }
    }

    @Bindable var viewModel: LiveCaptionViewModel
    let focus: Focus?
    @State private var path: [SettingsSection]

    init(viewModel: LiveCaptionViewModel, focus: Focus? = nil) {
        self.viewModel = viewModel
        self.focus = focus
        _path = State(initialValue: focus.map { [$0.page] } ?? [])
    }

    @State private var initialFocusHandled = false
    @State private var hasDamagedCopy = false
    @State private var confirmingDamagedCopyDelete = false
    @State private var deletingDamagedCopy = false
    @State private var damagedCopyDeleteFailed = false
    @State private var showingEnrollment = false
    @State private var showingRecordingImporter = false
    /// The clear question on screen, as it was asked: it says where the
    /// lines go, as the caption screen's does and Android's Settings does,
    /// and Delete keeps to it (see `ClearQuestion`). It used to say nothing
    /// and clear even when the save made on clearing failed.
    @State private var clearQuestion: ClearQuestion?
    @State private var isOnScreen = false
    @State private var renamingProfile: SpeakerProfile?
    @State private var renameText = ""
    @State private var mergeQuestion: (profile: SpeakerProfile, target: String)?
    /// A saved speaker swiped away, waiting for a yes: getting them back
    /// means recording their voice again.
    @State private var pendingSpeakerRemoval: String?
    /// iOS has notifications for Ozen switched off, so the "notify when the
    /// screen is off" switch can't do anything until they're allowed.
    @State private var notificationsBlocked = false
    @State private var notificationReach: NotificationReach?
    /// iOS has Live Activities for Ozen switched off, so the lock screen
    /// captions switch can't show anything until they're allowed.
    @State private var lockScreenBlocked = false
    /// What's typed in the cloud key field. The saved key itself is
    /// never read back onto the screen, only whether there is one.
    @State private var cloudKeyDraft = ""
    @State private var hasCloudKey = CloudKeyStore.hasKey()
    @State private var cloudKeySaveFailed = false
    @State private var homeServerAddressDraft = ""
    /// The saved address last put in the field (see `HomeServer.addressField`).
    @State private var homeServerAddressLoaded = ""
    @State private var homeServerCodeDraft = ""
    @State private var hasHomeServerCode = HomeServerCodeStore.hasKey
    @State private var homeServerCheck: HomeServerCheck?
    /// Bumped whenever what a check tested changes, so an answer still on
    /// its way for the old address, code or setting is thrown away.
    @State private var homeServerCheckGeneration = 0
    @State private var cloudKeyCheckGeneration = 0
    /// The current service's last key check, kept by the view model so it
    /// is still there when Settings opens again.
    private var cloudKeyCheck: CloudKeyCheck? {
        get { viewModel.cloudKeyChecks[viewModel.settings.cloudProvider] }
        nonmutating set { viewModel.cloudKeyChecks[viewModel.settings.cloudProvider] = newValue }
    }
    @State private var isCheckingHomeServer = false
    @State private var confirmingHomeServerCodeDelete = false
    @State private var confirmingCloudKeyDelete = false
    @State private var credentialDeletionError: String?
    @State private var askingCloudConsent = false
    /// The better model, tapped while captions listen: switching would stop
    /// them for its download, so it waits for a yes, as in the model list.
    @State private var pendingBetterModel: WhisperModelOption?
    /// The question was asked by Close, so either answer closes Settings.
    @State private var closingAfterCloudConsent = false
    @State private var confirmingWalkthrough = false
    @State private var homeServerCodeSaveFailed = false
    @State private var homeServerAddressNotKept = false
    @State private var entriesNotKeptAlert = false
    @State private var keyAlsoNotKept = false
    @FocusState private var editingField: EntryField?
    @AccessibilityFocusState private var savedFieldFocus: EntryField?
    @AccessibilityFocusState private var sectionFocus: SettingsSection?

    private enum EntryField { case address, code, cloudKey }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Keep each label by its end of the slider, even when the two
    /// translations need separate lines.
    private func sliderEnds(_ low: String, _ high: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                Text(low).fixedSize()
                Spacer(minLength: 0)
                Text(high).fixedSize()
            }
            VStack(spacing: 2) {
                Text(low)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(high)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }

    private func heading(_ section: SettingsSection) -> some View {
        Text(section.title)
            .textCase(nil)
            .font(.title3.bold())
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused($sectionFocus, equals: section)
    }

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder
    private var busyIndicator: some View {
        if reduceMotion {
            Image(systemName: "hourglass")
        } else {
            ProgressView()
        }
    }

    private static var voiceSample: String { tr("שלום, זה קול הטלפון. ככה אני נשמע.", "Hello, this is the phone’s voice. This is how I sound.") }

    @ViewBuilder
    private var engineOptions: some View {
        switch viewModel.settings.engine {
        case .whisperKit: whisperModelSection
        case .appleSpeech: appleSpeechSection
        case .cloud: cloudSection
        case .homeServer: homeServerSection
        }
    }

    private var sectionsMenu: some View {
        SettingsSectionsMenu(engine: viewModel.settings.engine) { section in
            initialFocusHandled = true
            editingField = nil
            path = [section]
        }
        .foregroundStyle(OzenPalette.teal)
    }

    private func row(_ section: SettingsSection, _ symbol: String, _ value: String = "", title: String? = nil, last: Bool = false) -> some View {
        NavigationLink(value: section) {
            SettingsGroupRow(symbol: symbol, title: title ?? section.title, value: value, last: last)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settingsGroup-\(section)")
    }

    private func block(@ViewBuilder rows: () -> some View) -> some View {
        VStack(spacing: 0, content: rows)
            .background(OzenPalette.card, in: .rect(cornerRadius: 22, style: .continuous))
    }

    private var sourceName: String {
        switch viewModel.settings.engine {
        case .whisperKit: tr("טלפון", "Phone")
        case .cloud: viewModel.settings.cloudProvider.name
        case .homeServer, .appleSpeech: engineName(viewModel.settings.engine)
        }
    }

    private var settingsIndex: some View {
        ScrollView {
            VStack(spacing: 18) {
                SheetHeading(title: tr("הגדרות", "Settings")) {
                    sectionsMenu
                    SheetClose(action: close)
                }
                .padding(.leading, 4)
                CaptionSizeControl(viewModel: viewModel, identifier: "settingsTextSize")
                block {
                    row(.display, "circle.lefthalf.filled", CaptionTheme.name(for: viewModel.display.theme))
                    row(.spokenLanguage, "globe", viewModel.settings.spokenLanguage.spokenName)
                    row(.engine, "waveform", sourceName, last: true)
                }
                block {
                    row(.speakers, "person.2", "\(SavedSpeaker.grouping(viewModel.settings.speakerProfiles).count)")
                    row(.alerts, "bell", viewModel.soundAlertPreferences.isEnabled || viewModel.keywordAlerts.contains(where: \.isEnabled) ? tr("פעיל", "On") : tr("כבוי", "Off"))
                    row(.vocabulary, "quote.bubble", "\(viewModel.vocabulary.count)", title: tr("שמות ומילים", "Names and words"), last: true)
                }
                block {
                    row(.speech, "speaker.wave.2", NumberText.decimal(Double(viewModel.speechRate), places: 2), title: tr("להגיד", "Say"), last: true)
                }
                block {
                    NavigationLink {
                        HistoryView(viewModel: viewModel, fromSettings: true)
                    } label: {
                        SettingsGroupRow(symbol: SettingsSection.history.symbol, title: tr("שיחות קודמות", "Previous conversations"), value: "", last: false)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("historyRow")
                    row(.maintenance, "questionmark.circle")
                    row(.about, "lock", Self.versionString, last: true)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 24)
            .padding(.bottom, 40)
        }
        .background(OzenPalette.page)
        .navigationTitle(tr("הגדרות", "Settings"))
        .toolbar(.hidden, for: .navigationBar)
    }

    @ViewBuilder
    private func pageRows(_ section: SettingsSection) -> some View {
        switch section {
        case .display:
            displaySection.id(SettingsSection.display)
            displayOptionsSection
        case .spokenLanguage, .appLanguage:
            spokenLanguageSection.id(SettingsSection.spokenLanguage)
            languageSection.id(SettingsSection.appLanguage)
        case .engine, .engineOptions:
            helperSettingsNote
            engineSection.id(SettingsSection.engine)
            engineOptions.id(SettingsSection.engineOptions(viewModel.settings.engine))
        case .speakers, .behavior:
            speakersSection.id(SettingsSection.speakers)
            behaviourSection.id(SettingsSection.behavior)
        case .alerts:
            alertsSection.id(SettingsSection.alerts)
        case .vocabulary:
            vocabularySection.id(SettingsSection.vocabulary)
        case .speech:
            speechSection.id(SettingsSection.speech)
        case .history:
            historySection.id(SettingsSection.history)
        case .maintenance, .shortcuts:
            helperSettingsNote
            helperPhoneSection
            maintenanceSection.id(SettingsSection.maintenance)
            siriSection.id(SettingsSection.shortcuts)
        case .about:
            aboutSection.id(SettingsSection.about)
        }
    }

    private func settingsForm(_ section: SettingsSection) -> some View {
        ScrollViewReader { proxy in
            Form {
                Text(section.page.title)
                    .font(.largeTitle.bold())
                    .foregroundStyle(OzenPalette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($sectionFocus, equals: section.page)
                    .accessibilityIdentifier("settingsPage-\(section)")
                    .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
                    .listRowBackground(Color.clear)
                pageRows(section)
                    .listRowBackground(OzenPalette.card)
            }
            .scrollContentBackground(.hidden)
            .background(OzenPalette.page)
            .contentMargins(.top, 8, for: .scrollContent)
            .listSectionSpacing(14)
            .headerProminence(.increased)
            .onAppear { isOnScreen = true }
            .onDisappear { isOnScreen = false }
            .modifier(ScrollsToFocus(focus: focus, proxy: proxy, handled: $initialFocusHandled))
            .task(id: section) {
                guard focus == nil || initialFocusHandled else { return }
                switch section {
                case .engineOptions, .shortcuts, .behavior, .appLanguage:
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    proxy.scrollTo(section, anchor: .top)
                default: break
                }
                sectionFocus = section
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { sectionsMenu }
                ToolbarItem(placement: .confirmationAction) { SheetClose(action: close) }
            }
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            settingsIndex
                .accessibilityIdentifier("settingsScreen")
                .navigationDestination(for: SettingsSection.self) { section in
                    settingsForm(section)
                        .accessibilityIdentifier("settingsScreen")
                }
        }
        .tint(OzenPalette.teal)
        .presentationCornerRadius(34)
        .asksBeforeSwitchingModel($pendingBetterModel, viewModel: viewModel)
        .alert(
            tr("המחיקה נכשלה", "Deletion failed"),
            isPresented: Binding(get: { credentialDeletionError != nil }, set: { if !$0 { credentialDeletionError = nil } }),
            presenting: credentialDeletionError
        ) { _ in
            Button(tr("אישור", "OK"), role: .cancel) {}
        } message: { message in
            Text(message)
        }
        .alert(SavingTroubleNotice.title, isPresented: $entriesNotKeptAlert) {
            Button(tr("נסו שוב", "Try again")) {
                if keyAlsoNotKept {
                    closingAfterCloudConsent = true
                    allowAndSaveCloudKey()
                } else {
                    closeStoringEntries(keyKept: true)
                }
            }
            Button(tr("לסגור בכל זאת", "Close anyway")) { dismiss() }
        } message: {
            Text(entriesNotKeptMessage)
        }
        // On the stack, not the key field: asked by Close with the
        // field scrolled away, the question never appeared.
        .alert(tr("לשלוח את הקול ל־%1?", "Send the audio to %1?", args: ["\(viewModel.settings.cloudProvider.name)"]), isPresented: $askingCloudConsent) {
            Button(tr("לאשר ולשמור", "Allow and save"), action: allowAndSaveCloudKey)
            Button(tr("ביטול", "Cancel"), role: .cancel) {
                if closingAfterCloudConsent { closeStoringEntries(keyKept: true) }
                closingAfterCloudConsent = false
            }
        } message: {
            Text(tr("כשהכתוביות מגיעות מ־%1, הקול מהמיקרופון נשלח לשירות דרך האינטרנט, יחד עם השמות, המילים המיוחדות והמילים החשובות. על מה שנשלח חלים תנאי השימוש ומדיניות הפרטיות של %1. בלי אישור שלכם, המפתח לא יישמר ושום דבר לא יישלח.", "While captions come from %1, the audio from the microphone is sent to it over the internet, together with the names and special words and the important words. %1’s own terms and privacy policy apply to what it receives. Without your OK, the key isn’t saved and nothing is sent.", args: ["\(viewModel.settings.cloudProvider.name)"]))
        }
        // Choosing another engine, or turning quiet hours on, slides its
        // rows in and out rather than having the form jump.
        .animation(reduceMotion ? nil : .default, value: viewModel.settings.engine)
        .animation(reduceMotion ? nil : .default, value: viewModel.quietHours.isEnabled)

        // The form can check even while the speaker rows are off screen.
        .task(id: viewModel.settingsWereReset) {
            let exists = await viewModel.hasDamagedSettingsCopy()
            guard !Task.isCancelled else { return }
            hasDamagedCopy = exists
            damagedCopyDeleteFailed = false
        }
        .sheet(isPresented: $showingEnrollment) {
            SpeakerEnrollmentView(viewModel: viewModel)
                .alertOverlay(for: viewModel)
                .pageSized()
        }
        .fileImporter(isPresented: $showingRecordingImporter, allowedContentTypes: [.audio], allowsMultipleSelection: true) { picked in
            if case .success(let urls) = picked { viewModel.startRecordingImport(urls) }
        }
        .alert(
            tr("הקלטות", "Recordings"),
            isPresented: Binding(get: { viewModel.recordingImport != nil }, set: { if !$0 { viewModel.recordingImport = nil } }),
            presenting: viewModel.recordingImport
        ) { _ in
            Button(tr("אישור", "OK"), role: .cancel) {}
        } message: { result in
            Text(result.summary)
        }
        .alert(
            tr("שינוי שם", "Rename"),
            isPresented: Binding(get: { renamingProfile != nil }, set: { if !$0 { renamingProfile = nil } })
        ) {
            TextField(tr("שם", "Name"), text: $renameText)
                .autocorrectionDisabled()
            Button(tr("שמירה", "Save")) {
                if let profile = renamingProfile {
                    if let target = viewModel.mergeTarget(id: profile.id, renamingTo: renameText) {
                        mergeQuestion = (profile, target)
                    } else {
                        viewModel.renameProfile(id: profile.id, to: renameText)
                    }
                }
                renamingProfile = nil
            }
            Button(tr("ביטול", "Cancel"), role: .cancel) { renamingProfile = nil }
        } message: {
            Text(tr("השם החדש יופיע גם בשורות שכבר מוצגות.", "The new name will also appear on lines already in the captions."))
        }
        .alert(
            SavedPersonMerge.question(mergingInto: mergeQuestion?.target ?? "").title,
            isPresented: Binding(get: { mergeQuestion != nil }, set: { if !$0 { mergeQuestion = nil } })
        ) {
            Button(tr("מיזוג", "Merge")) {
                if let question = mergeQuestion {
                    viewModel.renameProfile(id: question.profile.id, to: question.target)
                }
                mergeQuestion = nil
            }
            Button(tr("ביטול", "Cancel"), role: .cancel) {
                renamingProfile = mergeQuestion?.profile
                mergeQuestion = nil
            }
        } message: {
            Text(speakerMergeExplanation)
        }
        .confirmationDialog(
            tr("למחוק את %1 מהדוברים השמורים?", "Delete %1 from saved speakers?", args: ["\(pendingSpeakerRemoval ?? "")"]),
            isPresented: Binding(get: { pendingSpeakerRemoval != nil }, set: { if !$0 { pendingSpeakerRemoval = nil } }),
            titleVisibility: .visible,
            presenting: pendingSpeakerRemoval
        ) { name in
            Button(tr("מחיקה", "Delete"), role: .destructive) { viewModel.removeSpeaker(named: name) }
            Button(tr("ביטול", "Cancel"), role: .cancel) {}
        } message: { name in
            Text(Self.speakerRemovalMessage(for: name, profiles: viewModel.settings.speakerProfiles))
        }
        .confirmationDialog(
            tr("למחוק את כל הכתוביות מהמסך?", "Delete all captions from the screen?"),
            isPresented: Binding(get: { clearQuestion != nil }, set: { if !$0 { clearQuestion = nil } }),
            titleVisibility: .visible,
            presenting: clearQuestion
        ) { question in
            Button(tr("מחיקה", "Delete"), role: .destructive) {
                guard !viewModel.clear(after: question) else { return }
                // Asked again with what is true now, unless the person
                // has moved on meanwhile: opened History in those
                // 400 ms, the question came up over it.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(400))
                    guard isOnScreen else { return }
                    clearQuestion = viewModel.clearQuestion
                }
            }
            Button(tr("ביטול", "Cancel"), role: .cancel) {}
        } message: { question in
            Text(question.text)
        }
        // A pushed guide hides the form while the person is still entering the code.
        .interactiveDismissDisabled(hasUnsavedCloudKey || hasPendingHomeEntries)
        .onDisappear {
            if !saveUnsavedEntries() { Announcement.post(entriesNotKeptMessage) }
        }
    }

    private var helperSettingsNote: some View {
        Section {
            Label(tr("ההגדרות מכאן והלאה מיועדות למי שהגדיר את הטלפון", "The settings from here on are for whoever set up the phone"), systemImage: "wrench.and.screwdriver")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private var helperPhoneSection: some View {
        Section {
            TextField(tr("מספר טלפון לקבלת הודעות", "Your phone number"), text: Binding(get: { viewModel.helperPhone }, set: { viewModel.helperPhone = $0 }))
                // A filled field is read as its value alone, with no name.
                .accessibilityLabel(tr("מספר טלפון לקבלת הודעות", "Your phone number"))
                .keyboardType(.phonePad)
                .textContentType(.telephoneNumber)
                .accessibilityIdentifier("helperPhoneField")
        } footer: {
            Text(tr("כשיש בעיה בכתוביות שדורשת עזרה ממי שהגדיר את הטלפון, יופיע במסך הכתוביות כפתור להכנת הודעה עם תיאור הבעיה. המספר נשמר רק בטלפון הזה.", "When captions need something only you can fix, the caption screen shows a button that writes you a message with the problem. The number stays on this phone."))
        }
    }

    // MARK: - Engine

    private var engineBinding: Binding<TranscriptionEngineKind> {
        Binding(
            get: { viewModel.settings.engine },
            set: { kind in
                forgetHomeServerCheck()
                Task { await viewModel.setEngine(kind) }
            }
        )
    }

    private var engineSection: some View {
        Section {
            Picker(SettingsSection.engine.title, selection: engineBinding) {
                ForEach(TranscriptionEngineKind.allCases, id: \.self) { kind in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(engineName(kind))
                        Text(Self.engineSummary(kind, spokenLanguage: viewModel.settings.spokenLanguage))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .tag(kind)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } footer: {
            Text(tr("שינוי המנוע מפעיל מחדש את ההאזנה. הכתוביות שכבר על המסך נשארות.", "Changing the engine restarts listening. Captions already on screen stay."))
        }
    }

    private func engineName(_ kind: TranscriptionEngineKind) -> String {
        kind.displayName
    }

    static func engineSummary(_ kind: TranscriptionEngineKind, spokenLanguage: UILanguage) -> String {
        let hebrew = spokenLanguage == .hebrew
        switch kind {
        case .whisperKit:
            return hebrew
                ? tr("מודל בקוד פתוח שפועל בטלפון עצמו. עברית טובה, ואפשר לבחור את גודל המודל.", "An open-source model that runs on the phone. Good Hebrew, and you can choose the model size.")
                : tr("מודל בקוד פתוח שפועל בטלפון. אפשר לבחור את גודל המודל. הדיוק תלוי במודל ובשפה.", "An open-source model runs on the phone. You can choose its size. Accuracy varies by model and language.")
        case .appleSpeech:
            return hebrew
                ? tr("מובנה ב־iOS. מהיר מאוד, אבל זיהוי עברית בתוך המכשיר לא זמין בכל הגרסאות.", "Built into iOS. Very fast, but on-device Hebrew isn’t available in every version.")
                : tr("מובנה ב־iOS. מהיר מאוד, אבל זיהוי של השפה שלכם בתוך המכשיר לא זמין בכל הגרסאות.", "Built into iOS. Very fast, but on-device support for your language isn’t available in every version.")
        case .cloud:
            return hebrew
                ? tr("רק לאחר אישור נשלח הקול לשירות הענן שתבחרו. בעברית ייתכנו יותר טעויות מאשר במודל שבטלפון. דרושים חיבור לאינטרנט ומפתח לשירות.", "With your permission, audio is sent to the cloud service you choose. Hebrew captions may be less accurate than on the phone. Requires internet access and a service key.")
                : tr("רק לאחר אישור נשלח הקול לשירות הענן שתבחרו. הדיוק תלוי בשפה ובשירות. דרושים חיבור לאינטרנט ומפתח לשירות.", "With your permission, audio is sent to the cloud service you choose. Accuracy varies by language and service. Requires internet access and a service key.")
        case .homeServer:
            return hebrew
                ? tr("מחשב של המשפחה עם כרטיס מסך כותב את הכתוביות: אותו מודל עברית, מהר בהרבה, והטלפון לא מתחמם. כשאין אליו חיבור, הטלפון ממשיך לבד אם יש בו גיבוי.", "A family computer with a graphics card writes the captions: the same Hebrew model, much faster, and the phone stays cool. When it can’t be reached, the phone carries on by itself if it has the backup.")
                : tr("מחשב של המשפחה עם כרטיס מסך כותב את הכתוביות: אותו מודל, מהר בהרבה, והטלפון לא מתחמם. כשאין אליו חיבור, הטלפון ממשיך לבד אם יש בו גיבוי.", "A family computer with a graphics card writes the captions: the same model, much faster, and the phone stays cool. When it can’t be reached, the phone carries on by itself if it has the backup.")
        }
    }

    // MARK: - Whisper model

    private var whisperModelSection: some View {
        Section {
            NavigationLink {
                ModelManagerView(viewModel: viewModel)
            } label: {
                SettingsValueLabel(title: tr("מודל", "Model"), value: currentModelLabel)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("modelManagerRow")
            if viewModel.settings.runsWeakerModel, let recommended = WhisperModelCatalog.option(for: viewModel.settings.recommendedWhisperVariant) {
                Button {
                    Task {
                        if await viewModel.acceptBetterModelOffer() { pendingBetterModel = recommended }
                    }
                } label: {
                    Label(viewModel.settings.spokenLanguage == .hebrew
                          ? tr("המודל הזה טועה בהרבה מילים בעברית. הקישו כדי לעבור למודל ״\u{2068}%1\u{2069}״, %2", "This model gets many Hebrew words wrong. Tap to switch to %1, %2", args: ["\(recommended.displayName)", "\(recommended.sizeLabel)"])
                          : tr("המודל הזה אומן לעברית בלבד. הקישו כדי לעבור למודל ״\u{2068}%1\u{2069}״, %2", "This model was trained for Hebrew only. Tap to switch to %1, %2", args: ["\(recommended.displayName)", "\(recommended.sizeLabel)"]),
                          systemImage: "sparkles")
                }
                .accessibilityIdentifier("switchToRecommendedModel")
            }
            Toggle(tr("להוריד מודלים גם בחבילת הגלישה", "Download models on cellular data too"), isOn: $viewModel.allowCellularModelDownload)
        } header: {
            heading(.engineOptions(.whisperKit))
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if PhoneModelLanguage.writes(viewModel.settings.recommendedWhisperVariant, language: viewModel.settings.spokenLanguage) {
                    Text(viewModel.settings.spokenLanguage == .hebrew
                         ? tr("מודל גדול יותר מבין עברית טוב יותר, אבל מגיב לאט יותר. \u{2066}״%1״\u{2069} הוא הבחירה המומלצת. מודלים שוקלים מאות MB, ולכן כברירת מחדל הם יורדים רק ב־Wi‑Fi.", "A bigger model understands Hebrew better but responds more slowly. “%1” is the recommended choice. Models take up hundreds of MB, so by default they only download over Wi‑Fi.", args: ["\(recommendedModelName)"])
                         : tr("מודל גדול יותר מבין דיבור טוב יותר, אבל מגיב לאט יותר. \u{2066}״%1״\u{2069} הוא הבחירה המומלצת. מודלים שוקלים מאות MB, ולכן כברירת מחדל הם יורדים רק ב־Wi‑Fi.", "A bigger model understands speech better but responds more slowly. “%1” is the recommended choice. Models take up hundreds of MB, so by default they only download over Wi‑Fi.", args: ["\(recommendedModelName)"]))
                } else {
                    Text(tr("מודלים שוקלים מאות MB, ולכן כברירת מחדל הם יורדים רק ב־Wi‑Fi.", "Models take up hundreds of MB, so by default they only download over Wi‑Fi."))
                }
                if let note = PhoneModelLanguage.note(for: viewModel.settings.whisperModelVariant, language: viewModel.settings.spokenLanguage) {
                    Text(note)
                        .accessibilityIdentifier("modelLanguageNote")
                }
            }
        }
    }

    private var recommendedModelName: String {
        let variant = viewModel.settings.recommendedWhisperVariant
        return WhisperModelCatalog.option(for: variant)?.displayName ?? variant
    }

    private var currentModelLabel: String {
        let variant = viewModel.settings.whisperModelVariant
        guard let option = WhisperModelCatalog.option(for: variant) else { return variant }
        return "\(option.displayName) · \(option.sizeLabel)"
    }

    // MARK: - Apple speech

    private var serverFallbackBinding: Binding<Bool> {
        Binding(
            get: { viewModel.settings.allowServerFallbackForAppleSpeech },
            set: { allowed in Task { await viewModel.setAllowServerFallback(allowed) } }
        )
    }

    private var appleSpeechSection: some View {
        Section {
            Toggle(tr("לאפשר עיבוד בשרתי אפל", "Allow processing on Apple’s servers"), isOn: serverFallbackBinding)
        } header: {
            heading(.engineOptions(.appleSpeech))
        } footer: {
            Text(tr("כשהאפשרות כבויה, זיהוי הדיבור של אפל פועל רק במכשיר. אם מפעילים אותה, הקול יכול להישלח לשרתי אפל כשהמכשיר לא יכול לזהות בעצמו את השפה שנבחרה.", "When this is off, Apple’s speech recognition works only on this device. If you turn it on, audio can go to Apple’s servers when this device can’t recognize the selected language on its own."))
        }
    }

    // MARK: - Cloud

    private var cloudModelBinding: Binding<String> {
        Binding(
            get: { viewModel.settings.cloudModel },
            set: { model in Task { await viewModel.setCloudModel(model) } }
        )
    }

    private var cloudProviderBinding: Binding<CloudProvider> {
        Binding(
            get: { viewModel.settings.cloudProvider },
            set: { provider in
                cloudKeyDraft = ""
                cloudKeySaveFailed = false
                cloudKeyCheckGeneration += 1
                hasCloudKey = CloudKeyStore.hasKey(for: provider)
                Task { await viewModel.setCloudProvider(provider) }
            }
        )
    }

    /// At the largest text sizes a menu's value kept its first and last
    /// letters only: "G…ini" beside its label, still "Goo…emini" with the
    /// label hidden, as a menu button holds one line. There the row opens a
    /// page with the choices, as the phone's own Settings do at those sizes,
    /// and shows the value wrapped under its name. A menu with a wrapping
    /// label came first, but in a Form row it never opened: the row's own
    /// button took the tap.
    @ViewBuilder
    private func menuRow<Value: Hashable, Choices: View>(_ title: String, selection: Binding<Value>, value: String, @ViewBuilder choices: () -> Choices) -> some View {
        let picker = Picker(title, selection: selection, content: choices)
        if dynamicTypeSize.isAccessibilitySize {
            NavigationLink {
                Form {
                    picker
                        .pickerStyle(.inline)
                        .labelsHidden()
                }
                .navigationTitle(title)
            } label: {
                SettingsValueLabel(title: title, value: value)
            }
            .accessibilityElement(children: .combine)
        } else {
            picker
        }
    }

    private func cloudModelName(_ model: String) -> String {
        model == CloudSpeech.fastModel
            ? tr("מהיר (Gemini Flash Lite)", "Fast (Gemini Flash Lite)")
            : tr("מדויק יותר, קצת יותר איטי (Gemini Flash)", "More accurate, a bit slower (Gemini Flash)")
    }

    private var cloudSection: some View {
        Section {
            menuRow(tr("שירות", "Service"), selection: cloudProviderBinding, value: viewModel.settings.cloudProvider.name) {
                ForEach(CloudProvider.allCases, id: \.self) { provider in
                    Text(provider.name).tag(provider)
                }
            }
            .accessibilityIdentifier("cloudServicePicker")
            .onAppear { hasCloudKey = CloudKeyStore.hasKey(for: viewModel.settings.cloudProvider) }
            .task(id: viewModel.settings.cloudProvider) { await checkSavedKeyIfUnchecked() }
            if !viewModel.settings.cloudProvider.covers(languageCode: viewModel.settings.languageCode) {
                Label(tr("השירות הזה לא מתמלל את השפה שמדברים בה. בחרו שירות אחר.", "This service can’t caption the language being spoken. Choose another service."), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.readable(.red))
            }
            // A refused key isn't shown as a green "saved" with the refusal
            // a scroll further down: the refusal takes the green line's place.
            if hasCloudKey {
                if let cloudKeyCheck, cloudKeyCheck.refusesKey {
                    cloudKeyCheckLabel(cloudKeyCheck)
                } else {
                    Label(tr("מפתח שמור בטלפון", "Key saved on the phone"), systemImage: "key.fill")
                        .foregroundStyle(OzenPalette.teal)
                }
            } else {
                Text(tr("המפתח הוא קוד ארוך שמקבלים באתר של %1 אחרי שפותחים שם חשבון.", "A key is a long code you get from the %1 website after opening an account there.", args: ["\(viewModel.settings.cloudProvider.name)"]))
                Link(destination: viewModel.settings.cloudProvider.keyPage) {
                    Label(tr("פתיחת האתר של %1", "Open the %1 website", args: ["\(viewModel.settings.cloudProvider.name)"]), systemImage: "safari")
                }
            }
            SecureField(hasCloudKey ? tr("מפתח חדש במקום השמור", "New key instead of the saved one") : tr("הדביקו כאן את המפתח של %1", "Paste your %1 key here", args: ["\(viewModel.settings.cloudProvider.name)"]), text: $cloudKeyDraft)
                .textContentType(.password)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onSubmit(askCloudConsent)
                .focused($editingField, equals: .cloudKey)
                .accessibilityIdentifier("cloudKeyField")
            if hasUnsavedCloudKey {
                Button(tr("שמירת המפתח", "Save key"), action: askCloudConsent)
            }
            if cloudKeySaveFailed {
                Label(tr("המפתח לא נשמר. נסו שוב.", "The key wasn’t saved. Try again."), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.readable(.red))
            }
            if let cloudKeyCheck, !cloudKeyCheck.refusesKey {
                cloudKeyCheckLabel(cloudKeyCheck)
            }
            if hasCloudKey {
                Button(tr("מחיקת המפתח", "Delete key"), role: .destructive) {
                    confirmingCloudKeyDelete = true
                }
                .confirmationDialog(tr("למחוק את מפתח הענן?", "Delete the cloud key?"), isPresented: $confirmingCloudKeyDelete, titleVisibility: .visible) {
                    Button(tr("למחוק", "Delete"), role: .destructive) {
                        guard CloudKeyStore.remove(for: viewModel.settings.cloudProvider) else {
                            credentialDeletionError = tr("המפתח לא נמחק מהטלפון. נסו שוב.", "The key wasn’t deleted from the phone. Try again.")
                            return
                        }
                        cloudKeyCheckGeneration += 1
                        hasCloudKey = false
                        cloudKeyCheck = nil
                        Task { await viewModel.cloudKeyChanged() }
                    }
                    Button(tr("ביטול", "Cancel"), role: .cancel) {}
                } message: {
                    Text(tr("בלי המפתח, הכתוביות לא יוכלו להגיע מהענן עד שיזינו אותו שוב.", "Without the key, captions can’t come from the cloud until it’s entered again."))
                }
            }
            if viewModel.settings.cloudProvider == .openRouter {
                menuRow(tr("מודל", "Model"), selection: cloudModelBinding, value: cloudModelName(viewModel.settings.cloudModel)) {
                    ForEach(CloudSpeech.models, id: \.self) { model in
                        Text(cloudModelName(model)).tag(model)
                    }
                }
            }
        } header: {
            heading(.engineOptions(.cloud))
        } footer: {
            Text(cloudServiceFooter)
        }
    }

    private var cloudServiceFooter: String {
        switch viewModel.settings.cloudProvider {
        case .deepgram:
            tr("הקול נשלח דרך האינטרנט ל־Deepgram, שכותבת את הכתוביות. יחד איתו נשלחים גם השמות, המילים המיוחדות והמילים החשובות, כדי שייכתבו נכון. אוזן מבקשת מ־Deepgram לא להשתמש בקול כדי לשפר את המודלים שלה. הקול נשלח רק כשמישהו מדבר, וכל משפט נשלח שוב כל כמה שניות עד שהוא נגמר. שעת דיבור עולה בערך 65 סנט מהקרדיט של המפתח, ודיבור רצוף, כמו חדשות או הרצאה, עד פי אחד וחצי. חשבון Deepgram חדש מקבל 200 דולר של קרדיט חינם. בלי Wi‑Fi משתמשים בחבילת הגלישה: כמה מאות MB לשעת דיבור, ועד כ־500 MB. המפתח נשמר רק בטלפון. כשאין אינטרנט, מודל ה־Whisper שכבר נמצא בטלפון ממשיך לבד.", "The audio is sent over the internet to Deepgram, which writes the captions, together with the names and special words and the important words, so it can spell them; Deepgram is asked not to use it to improve its models. Only while someone is speaking; each sentence is sent again every few seconds until it ends. An hour of speech costs about 65 cents from the key’s credit, and unbroken talk like the news or a lecture up to about one and a half times that; a new Deepgram account comes with $200 of free credit. Away from Wi‑Fi it uses cellular data: a few hundred MB an hour of speech, up to about 500 MB. The key is saved only on the phone. Without internet, a Whisper model already on the phone carries on by itself.")
        case .soniox:
            tr("הקול נשלח דרך האינטרנט ל־Soniox, שכותבת את הכתוביות תוך כדי הדיבור. יחד איתו נשלחים גם השמות, המילים המיוחדות והמילים החשובות, כדי שייכתבו נכון. החיבור נשאר פתוח כל זמן שהכתוביות פועלות, ו־Soniox גובה תשלום על כל הקול שנשלח, כולל רגעי שקט: בערך 12 סנט לשעת כתוביות מהקרדיט של המפתח. בלי Wi‑Fi משתמשים בחבילת הגלישה, בערך 120 MB לשעה. המפתח נשמר רק בטלפון. כשאין אינטרנט, מודל ה־Whisper שכבר נמצא בטלפון ממשיך לבד.", "The audio is sent over the internet to Soniox, which writes the captions as the words are said, together with the names and special words and the important words, so it can spell them. The connection stays open while captions run, and Soniox charges for all the audio sent, quiet moments included: about 12 cents an hour of captions from the key’s credit. Away from Wi‑Fi it uses about 120 MB of cellular data an hour. The key is saved only on the phone. Without internet, a Whisper model already on the phone carries on by itself.")
        case .openAI:
            tr("הקול נשלח דרך האינטרנט ל־OpenAI, שכותבת את הכתוביות. יחד איתו נשלחים גם השמות, המילים המיוחדות והמילים החשובות, כדי שייכתבו נכון. הקול נשלח רק כשמישהו מדבר, וכל משפט נשלח שוב כל כמה שניות עד שהוא נגמר. שעת דיבור עולה בערך 90 סנט מהקרדיט של המפתח, ודיבור רצוף, כמו חדשות או הרצאה, עד פי אחד וחצי. בלי Wi‑Fi משתמשים בחבילת הגלישה: כמה מאות MB לשעת דיבור, ועד כ־500 MB. המפתח נשמר רק בטלפון. כשאין אינטרנט, מודל ה־Whisper שכבר נמצא בטלפון ממשיך לבד.", "The audio is sent over the internet to OpenAI, which writes the captions, together with the names and special words and the important words, so it can spell them. Only while someone is speaking; each sentence is sent again every few seconds until it ends. An hour of speech costs about 90 cents from the key’s credit, and unbroken talk like the news or a lecture up to about one and a half times that. Away from Wi‑Fi it uses cellular data: a few hundred MB an hour of speech, up to about 500 MB. The key is saved only on the phone. Without internet, a Whisper model already on the phone carries on by itself.")
        case .groq:
            tr("הקול נשלח דרך האינטרנט ל־Groq, שכותבת את הכתוביות בעזרת מודל ה־Whisper של OpenAI. יחד איתו נשלחים גם השמות, המילים המיוחדות והמילים החשובות, כדי שייכתבו נכון. כל משפט נשלח פעם אחת, בסופו, ולכן המילים מופיעות רק כשהמשפט נגמר. הסיבה: Groq מחייבת על כל בקשה כאילו נמשכה עשר שניות לפחות. שעת דיבור עולה עד כ־30 סנט מהקרדיט של המפתח. בתוכנית החינמית של Groq יש מגבלות שימוש, ואחרי שמגיעים אליהן, מודל ה־Whisper שבטלפון ממשיך לבד לזמן מה. בלי Wi‑Fi משתמשים בחבילת הגלישה, בערך 150 MB לשעת דיבור. המפתח נשמר רק בטלפון. כשאין אינטרנט, מודל ה־Whisper שכבר נמצא בטלפון ממשיך לבד.", "The audio is sent over the internet to Groq, which writes the captions with OpenAI’s Whisper model, together with the names and special words and the important words, so it can spell them. Each sentence is sent once, when it ends, so its words appear when it is finished: Groq counts every request as at least ten seconds. An hour of speech costs up to about 30 cents from the key’s credit; Groq’s free plan has usage limits, and past them the Whisper model on the phone carries on for a while. Away from Wi‑Fi it uses about 150 MB of cellular data an hour of speech. The key is saved only on the phone. Without internet, a Whisper model already on the phone carries on by itself.")
        case .elevenLabs:
            tr("הקול נשלח דרך האינטרנט ל־ElevenLabs, שכותבת את הכתוביות. יחד איתו נשלחים גם השמות, המילים המיוחדות והמילים החשובות, כדי שייכתבו נכון. הקול נשלח רק כשמישהו מדבר, וכל משפט נשלח שוב כל כמה שניות עד שהוא נגמר. שעת דיבור עולה בערך 70 סנט מהקרדיט של המפתח, ודיבור רצוף, כמו חדשות או הרצאה, עד פי אחד וחצי. בלי Wi‑Fi משתמשים בחבילת הגלישה: כמה מאות MB לשעת דיבור, ועד כ־500 MB. המפתח נשמר רק בטלפון. כשאין אינטרנט, מודל ה־Whisper שכבר נמצא בטלפון ממשיך לבד.", "The audio is sent over the internet to ElevenLabs, which writes the captions, together with the names and special words and the important words, so it can spell them. Only while someone is speaking; each sentence is sent again every few seconds until it ends. An hour of speech costs about 70 cents from the key’s credit, and unbroken talk like the news or a lecture up to about one and a half times that. Away from Wi‑Fi it uses cellular data: a few hundred MB an hour of speech, up to about 500 MB. The key is saved only on the phone. Without internet, a Whisper model already on the phone carries on by itself.")
        case .gemini:
            tr("הקול נשלח דרך האינטרנט ל־Google Gemini, שכותב את הכתוביות. יחד איתו נשלחים גם השמות, המילים המיוחדות והמילים החשובות, כדי שייכתבו נכון. בתוכנית החינמית של Google, החברה רשאית להשתמש במה שנשלח כדי לשפר את המוצרים שלה, ועובדים ב־Google עשויים לקרוא אותו. בתוכנית בתשלום זה לא קורה. הקול נשלח רק כשמישהו מדבר, וכל משפט נשלח שוב כל כמה שניות עד שהוא נגמר. שעת דיבור עולה בערך 75 סנט מהקרדיט של המפתח, ודיבור רצוף, כמו חדשות או הרצאה, עד פי אחד וחצי. בלי Wi‑Fi משתמשים בחבילת הגלישה: כמה מאות MB לשעת דיבור, ועד כ־500 MB. המפתח נשמר רק בטלפון. כשאין אינטרנט, מודל ה־Whisper שכבר נמצא בטלפון ממשיך לבד.", "The audio is sent over the internet to Google Gemini, which writes the captions, together with the names and special words and the important words, so it can spell them. On Google’s free plan, Google may use what is sent to improve its products, and people at Google may read it; with billing turned on, it doesn’t. Only while someone is speaking; each sentence is sent again every few seconds until it ends. An hour of speech costs about 75 cents from the key’s credit, and unbroken talk like the news or a lecture up to about one and a half times that. Away from Wi‑Fi it uses cellular data: a few hundred MB an hour of speech, up to about 500 MB. The key is saved only on the phone. Without internet, a Whisper model already on the phone carries on by itself.")
        case .speechmatics:
            tr("הקול נשלח דרך האינטרנט ל־Speechmatics, שכותבת את הכתוביות תוך כדי הדיבור. יחד איתו נשלחים גם השמות, המילים המיוחדות והמילים החשובות, כדי שייכתבו נכון. החיבור נשאר פתוח כל זמן שהכתוביות פועלות, ו־Speechmatics גובה תשלום על כל הקול שנשלח, כולל רגעי שקט: בערך 80 סנט לשעת כתוביות מהקרדיט של המפתח. חשבון Speechmatics חדש מקבל 100 דולר של קרדיט חינם. בלי Wi‑Fi משתמשים בחבילת הגלישה, בערך 120 MB לשעה. המפתח נשמר רק בטלפון. כשאין אינטרנט, מודל ה־Whisper שכבר נמצא בטלפון ממשיך לבד.", "The audio is sent over the internet to Speechmatics, which writes the captions as the words are said, together with the names and special words and the important words, so it can spell them. The connection stays open while captions run, and Speechmatics charges for all the audio sent, quiet moments included: about 80 cents an hour of captions from the key’s credit; a new Speechmatics account comes with $100 of free credit. Away from Wi‑Fi it uses about 120 MB of cellular data an hour. The key is saved only on the phone. Without internet, a Whisper model already on the phone carries on by itself.")
        case .assemblyAI:
            tr("הקול נשלח דרך האינטרנט ל־AssemblyAI, שכותבת את הכתוביות תוך כדי הדיבור. יחד איתו נשלחים גם השמות, המילים המיוחדות והמילים החשובות, כדי שייכתבו נכון. החיבור נשאר פתוח כל זמן שהכתוביות פועלות, ו־AssemblyAI גובה תשלום על כל הקול שנשלח, כולל רגעי שקט: בערך 57 סנט לשעת כתוביות מהקרדיט של המפתח. חשבון AssemblyAI חדש מקבל 50 דולר של קרדיט חינם. בלי Wi‑Fi משתמשים בחבילת הגלישה, בערך 120 MB לשעה. המפתח נשמר רק בטלפון. כשאין אינטרנט, מודל ה־Whisper שכבר נמצא בטלפון ממשיך לבד.", "The audio is sent over the internet to AssemblyAI, which writes the captions as the words are said, together with the names and special words and the important words, so it can spell them. The connection stays open while captions run, and AssemblyAI charges for all the audio sent, quiet moments included: about 57 cents an hour of captions from the key’s credit; a new AssemblyAI account comes with $50 of free credit. Away from Wi‑Fi it uses about 120 MB of cellular data an hour. The key is saved only on the phone. Without internet, a Whisper model already on the phone carries on by itself.")
        case .openRouter:
            tr("הקול נשלח דרך האינטרנט ל־OpenRouter, ומשם למודל של Google שכותב את הכתוביות. יחד איתו נשלחים גם השמות, המילים המיוחדות והמילים החשובות, כדי שייכתבו נכון. הקול נשלח רק כשמישהו מדבר, וכל משפט נשלח שוב כל כמה שניות עד שהוא נגמר. שעת דיבור עולה בערך 30 סנט מהקרדיט של המפתח (במודל המהיר: כ־15 סנט), ודיבור רצוף, כמו חדשות או הרצאה, עד פי אחד וחצי. בלי Wi‑Fi משתמשים בחבילת הגלישה: כמה מאות MB לשעת דיבור, ועד כ־500 MB. המפתח נשמר רק בטלפון. כשאין אינטרנט, מודל ה־Whisper שכבר נמצא בטלפון ממשיך לבד.", "The audio is sent over the internet to OpenRouter, and from there to a Google model that writes the captions, together with the names and special words and the important words, so it can spell them. Only while someone is speaking; each sentence is sent again every few seconds until it ends. An hour of speech costs about 30 cents from the key’s credit (the fast one: about 15 cents), and unbroken talk like the news or a lecture up to about one and a half times that. Away from Wi‑Fi it uses cellular data: a few hundred MB an hour of speech, up to about 500 MB. The key is saved only on the phone. Without internet, a Whisper model already on the phone carries on by itself.")
        }
    }

    private var homeServerSection: some View {
        Section {
            NavigationLink {
                HomeServerGuideView()
            } label: {
                Label(tr("איך מכינים את המחשב בבית", "How to set up the home computer"), systemImage: "questionmark.circle")
            }
            .accessibilityIdentifier("homeServerGuideRow")
            if viewModel.homeServerOutOfDate {
                Label {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(HomeServerUpdateNotice.title())
                            .foregroundStyle(.readable(.orange))
                        Text(HomeServerUpdateNotice.detail())
                            .font(.footnote)
                    }
                } icon: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .foregroundStyle(.readable(.orange))
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("homeServerUpdateNote")
                Link(HomeServerUpdateNotice.helpButton(), destination: HomeServerUpdateNotice.helpURL)
            }
            TextField(tr("כתובת המחשב", "Computer address"), text: $homeServerAddressDraft)
                // A filled field is read as its value alone, with no name.
                .accessibilityLabel(tr("כתובת המחשב", "Computer address"))
                .keyboardType(.URL)
                .textContentType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onSubmit(saveHomeServerAddressAndSay)
                .focused($editingField, equals: .address)
                .accessibilityFocused($savedFieldFocus, equals: .address)
                .onAppear {
                    let saved = viewModel.settings.homeServerAddress
                    homeServerAddressDraft = HomeServer.addressField(draft: homeServerAddressDraft, loaded: homeServerAddressLoaded, saved: saved)
                    if homeServerAddressDraft == saved { homeServerAddressLoaded = saved }
                    hasHomeServerCode = HomeServerCodeStore.hasKey
                }
            if homeServerAddressDraft.trimmingCharacters(in: .whitespacesAndNewlines) != viewModel.settings.homeServerAddress {
                Button(tr("שמירת הכתובת", "Save address"), action: saveHomeServerAddressAndSay)
            }
            if HomeServer.needsEncryptedAddress(homeServerAddressDraft) {
                Label(tr("מחוץ לרשת הביתית צריך להשתמש בכתובת שמתחילה ב־wss://", "Outside the home network, use the address that starts with wss://"), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.readable(.orange))
            } else if !homeServerAddressDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, HomeServer.url(from: homeServerAddressDraft) == nil {
                Label(tr("הכתובת לא נראית תקינה", "That address doesn’t look right"), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.readable(.orange))
            }
            if HomeServer.linkIsNotEncrypted(address: viewModel.settings.homeServerAddress, pin: viewModel.settings.homeServerCertificatePin) {
                Label(HomeServer.linkNotEncryptedText(), systemImage: "lock.open.fill")
                    .foregroundStyle(.readable(.orange))
                    .accessibilityIdentifier("homeServerNotEncryptedNote")
            }
            if hasHomeServerCode {
                Label(tr("קוד צימוד שמור בטלפון", "Pairing code saved on the phone"), systemImage: "key.fill")
                    .foregroundStyle(OzenPalette.teal)
            }
            let codeFieldName = hasHomeServerCode ? tr("קוד חדש במקום השמור", "New code instead of the saved one") : tr("קוד הצימוד מהמחשב", "The pairing code from the computer")
            SecureField(codeFieldName, text: $homeServerCodeDraft)
                .accessibilityLabel(codeFieldName)
                .accessibilityIdentifier("homeServerCodeField")
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onSubmit(saveHomeServerCodeAndSay)
                .focused($editingField, equals: .code)
                .accessibilityFocused($savedFieldFocus, equals: .code)
            if !homeServerCodeDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button(tr("שמירת הקוד", "Save code"), action: saveHomeServerCodeAndSay)
            }
            if homeServerAddressNotKept {
                Label(SavingTroubleNotice.title + ". " + tr("הכתובת לא נשמרה בטלפון.", "The address wasn’t kept on the phone."), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.readable(.red))
            }
            if homeServerCodeSaveFailed {
                Label(Self.homeServerCodeNotSavedText(), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.readable(.red))
            }
            if hasHomeServerCode || !homeServerCodeDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               HomeServer.url(from: viewModel.settings.homeServerAddress) != nil
                || HomeServer.unsavedAddress(draft: homeServerAddressDraft, saved: viewModel.settings.homeServerAddress) != nil {
                Button {
                    isCheckingHomeServer = true
                    // What is on screen is what gets tested: an address or
                    // code typed but not saved yet is saved first, as closing
                    // Settings would. Testing the saved ones showed
                    // "Connected" under an address that was never tried.
                    let typedAddress = HomeServer.unsavedAddress(draft: homeServerAddressDraft, saved: viewModel.settings.homeServerAddress)
                    let code = homeServerCodeDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    let stored = viewModel.storeHomeServerEntries(address: typedAddress, code: code)
                    if let typedAddress {
                        homeServerAddressDraft = typedAddress
                        homeServerAddressLoaded = typedAddress
                    }
                    if !code.isEmpty {
                        homeServerCodeSaveFailed = stored.codeFailed
                    }
                    if stored.codeSaved {
                        homeServerCodeDraft = ""
                        hasHomeServerCode = true
                    }
                    forgetHomeServerCheck()
                    homeServerAddressNotKept = stored.addressFailed
                    if stored.addressFailed { Announcement.post(SavingTroubleNotice.title) }
                    let generation = homeServerCheckGeneration
                    Task {
                        // Both entries are stored first, so captions
                        // reconnect once, not once for each.
                        let check = await viewModel.restartThenCheckHomeServer(stored)
                        isCheckingHomeServer = false
                        guard generation == homeServerCheckGeneration else { return }
                        guard let check else {
                            Announcement.post(Self.homeServerCodeNotSavedText())
                            return
                        }
                        homeServerCheck = check
                        var said = Self.homeServerCheckText(check, address: viewModel.settings.homeServerAddress, language: viewModel.settings.spokenLanguage)
                        if case .connected = check, viewModel.homeServerOutOfDate {
                            said += ". " + HomeServerUpdateNotice.title()
                            _ = viewModel.claimHomeServerUpdateAnnouncement()
                        }
                        UIAccessibility.post(notification: .announcement, argument: said)
                    }
                } label: {
                    HStack {
                        Text(tr("בדיקת חיבור", "Test connection"))
                        if isCheckingHomeServer {
                            Spacer()
                            busyIndicator.accessibilityHidden(true)
                        }
                    }
                }
                .disabled(isCheckingHomeServer)
                .accessibilityValue(isCheckingHomeServer ? tr("בודקים…", "Checking…") : "")
                .accessibilityIdentifier("homeServerTestButton")
                if let homeServerCheck {
                    homeServerCheckLabel(homeServerCheck)
                }
            }
            if viewModel.settings.engine == .homeServer {
                HomeServerBackupRow(viewModel: viewModel)
                    .id(Focus.homeServerBackup)
            }
            VStack(alignment: .leading, spacing: 8) {
                Self.homeServerBeamLabel(Int(viewModel.homeServerBeam))
                    .accessibilityHidden(true)
                Slider(value: $viewModel.homeServerBeam, in: Double(AppSettings.homeServerBeamRange.lowerBound)...Double(AppSettings.homeServerBeamRange.upperBound), step: 1)
                    .accessibilityLabel(tr("מהירות מול דיוק במחשב", "Speed or accuracy on the computer"))
                    .accessibilityValue(Self.homeServerBeamDescription(Int(viewModel.homeServerBeam)))
                    .accessibilityHint(tr("החליקו למעלה לדיוק רב יותר, ולמטה למהירות רבה יותר.", "Swipe up for more accurate, down for faster."))
                    .accessibilityIdentifier("homeServerBeamSlider")
                sliderEnds(tr("מהיר יותר", "Faster"), tr("מדויק יותר", "More accurate"))
                Text(tr("ההבדל בזמן ההמתנה קטן מאוד, חלקיק שנייה. עדיף להשאיר על 5, אלא אם אתם יודעים מה אתם עושים.", "The difference in waiting time is very small, a fraction of a second. Leave it at 5 unless you know what you’re doing."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if Int(viewModel.homeServerBeam) != AppSettings.default.homeServerBeam {
                    Button(tr("חזרה להגדרה הרגילה", "Back to the usual setting")) {
                        viewModel.homeServerBeam = Double(AppSettings.default.homeServerBeam)
                    }
                }
            }
            if hasHomeServerCode {
                Button(tr("מחיקת הקוד", "Delete code"), role: .destructive) {
                    confirmingHomeServerCodeDelete = true
                }
                .confirmationDialog(tr("למחוק את קוד המחשב?", "Delete the computer’s code?"), isPresented: $confirmingHomeServerCodeDelete, titleVisibility: .visible) {
                    Button(tr("למחוק", "Delete"), role: .destructive) {
                        guard HomeServerCodeStore.remove() else {
                            credentialDeletionError = tr("הקוד לא נמחק מהטלפון. נסו שוב.", "The code wasn’t deleted from the phone. Try again.")
                            return
                        }
                        hasHomeServerCode = false
                        forgetHomeServerCheck()
                        Task { await viewModel.homeServerCodeChanged() }
                    }
                    Button(tr("ביטול", "Cancel"), role: .cancel) {}
                } message: {
                    Text(tr("עד שיסרקו שוב את קוד ה־QR של המחשב, הכתוביות יגיעו מהגיבוי שבטלפון אם הוא הורד. אם הוא לא הורד, הן ייעצרו.", "Until the computer’s QR code is scanned again, captions come from the backup on the phone if it’s downloaded, and stop if it isn’t."))
                }
            }
        } header: {
            heading(.engineOptions(.homeServer))
        } footer: {
            Text(tr("הדרך הקלה: מכוונים את המצלמה של ה־%1 אל קוד ה־QR שמוצג במחשב, וכל השדות מתמלאים לבד. הקול נשלח למחשב שלכם, שכותב את הכתוביות ומחזיר אותן לטלפון, רק בזמן שהכתוביות פועלות. כשהטלפון והמחשב מחוברים לאותה רשת Wi‑Fi, כותבים את כתובת המחשב (למשל ‎192.168.1.20‎), ומכל מקום אחר, כתובת שמתחילה ב־wss://. הקוד נשמר רק בטלפון. כשאין חיבור למחשב, מודל ה־Whisper שבטלפון ממשיך לבד, בתנאי שהגיבוי שלמעלה כבר הורד. ״מהירות מול דיוק״: כשמשפט נגמר, המחשב שוקל כמה ניסוחים אפשריים ובוחר את הטוב ביותר. פחות ניסוחים מביאים את המשפט מהר יותר, אבל עם יותר טעויות.", "The easy way: point the %1’s Camera at the QR code the computer shows, and everything fills in by itself. The audio goes to your own computer, which writes the captions and sends them back, only while captions are on. On the same Wi‑Fi, enter the computer’s address (for example 192.168.1.20); from anywhere else, an address starting with wss://. The code is saved only on the phone. When the computer can’t be reached, the Whisper model on the phone carries on by itself, once the backup above has been downloaded. “Speed or accuracy”: when a sentence ends, the computer weighs several possible wordings and picks the best. Fewer wordings bring the sentence sooner, with more mistakes.", args: ["\(DeviceWord.brand)"]) + " " + tr("בלי Wi‑Fi משתמשים בחבילת הגלישה, בערך 120 MB לשעה.", "Away from Wi‑Fi it uses about 120 MB of cellular data an hour."))
        }
        .onChange(of: viewModel.homeServerBeam) { forgetHomeServerCheck() }
    }

    static func homeServerBeamLabel(_ beam: Int) -> some View {
        SettingsValueLabel(
            title: tr("מהירות מול דיוק", "Speed or accuracy"),
            value: homeServerBeamDescription(beam),
            alternatives: AppSettings.homeServerBeamRange.map { homeServerBeamDescription($0) }
        )
    }

    static func homeServerBeamDescription(_ beam: Int) -> String {
        let top = AppSettings.homeServerBeamRange.upperBound
        switch beam {
        case ...1: return tr("1 מתוך %1, הכי מהיר", "1 of %1, fastest", args: ["\(top)"])
        case AppSettings.default.homeServerBeam: return tr("%1 מתוך %2, הרגיל", "%1 of %2, usual", args: ["\(beam)", "\(top)"])
        case top...: return tr("%1 מתוך %1, הכי איטי", "%1 of %1, slowest", args: ["\(top)"])
        default: return tr("%1 מתוך %2", "%1 of %2", args: ["\(beam)", "\(top)"])
        }
    }

    @ViewBuilder
    private func homeServerCheckLabel(_ check: HomeServerCheck) -> some View {
        let text = Self.homeServerCheckText(check, address: viewModel.settings.homeServerAddress, language: viewModel.settings.spokenLanguage)
        switch check {
        case .connected:
            Label(text, systemImage: "checkmark.circle.fill")
                .foregroundStyle(OzenPalette.teal)
        case .codeRefused, .pairingChanged:
            Label(text, systemImage: "key.slash")
                .foregroundStyle(.readable(.red))
        case .unreachable:
            Label(text, systemImage: "desktopcomputer.trianglebadge.exclamationmark")
                .foregroundStyle(.readable(.orange))
        case .notSetUp:
            Label(text, systemImage: "questionmark.circle")
                .foregroundStyle(.secondary)
        case .needsEncryptedAddress:
            Label(text, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.readable(.orange))
        case .answeredWrongly, .busy, .secureMismatch, .languageNotCovered:
            Label(text, systemImage: "desktopcomputer.trianglebadge.exclamationmark")
                .foregroundStyle(.readable(.orange))
        }
    }

    static func homeServerCheckText(_ check: HomeServerCheck, address: String, language: UILanguage) -> String {
        switch check {
        case .connected(let milliseconds):
            tr("מחובר: המחשב ענה תוך %1 אלפיות שנייה", "Connected: the computer answered in %1 ms", args: ["\(milliseconds)"])
        case .codeRefused:
            tr("המחשב ענה, אבל לא קיבל את הקוד. סרקו שוב את קוד ה־QR או הקלידו את הקוד מחדש.", "The computer answered but didn’t accept the code. Scan the QR code again or retype the code.")
        case .pairingChanged:
            HomeServer.pairingChangedText()
        case .unreachable:
            HomeServer.unreachableText(address: address, localNetworkHint: true)
        case .notSetUp:
            tr("הכתובת או הקוד חסרים", "The address or code is missing")
        case .needsEncryptedAddress:
            tr("מחוץ לרשת הביתית צריך להשתמש בכתובת שמתחילה ב־wss://", "Outside the home network, use the address that starts with wss://")
        case .answeredWrongly:
            HomeServer.answeredWronglyText()
        case .busy:
            HomeServer.busyText()
        case .secureMismatch:
            HomeServer.secureMismatchText()
        case .languageNotCovered:
            HomeServer.languageNotCoveredTitle(language: language)
        }
    }

    private var hasPendingHomeEntries: Bool {
        homeServerAddressNotKept || !homeServerCodeDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || HomeServer.unsavedAddress(draft: homeServerAddressDraft, saved: viewModel.settings.homeServerAddress) != nil
    }

    private var entriesNotKeptMessage: String {
        let address = tr("הכתובת של המחשב בבית לא נשמרה בטלפון, ותיעלם אחרי הפעלה מחדש.", "The home computer’s address wasn’t kept on the phone, and will be lost after a restart.")
        var reasons: [String] = []
        if homeServerAddressNotKept { reasons.append(address) }
        if homeServerCodeSaveFailed { reasons.append(Self.homeServerCodeNotSavedText()) }
        if keyAlsoNotKept { reasons.append(tr("המפתח לא נשמר. נסו שוב.", "The key wasn’t saved. Try again.")) }
        return reasons.joined(separator: " ")
    }

    /// Typed but never saved with Return or the button: kept as Settings
    /// closes instead of silently dropped.
    private func saveUnsavedEntries() -> Bool {
        let address = HomeServer.unsavedAddress(draft: homeServerAddressDraft, saved: viewModel.settings.homeServerAddress)
        if let address {
            homeServerAddressDraft = address
            homeServerAddressLoaded = address
            forgetHomeServerCheck()
        }
        let code = homeServerCodeDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let stored = viewModel.storeHomeServerEntries(address: address, code: code)
        homeServerCodeSaveFailed = stored.codeFailed
        if stored.codeSaved {
            homeServerCodeDraft = ""
            forgetHomeServerCheck()
            hasHomeServerCode = true
        }
        if stored.needsRestart {
            Task { await viewModel.restartForHomeServerEntries(stored) }
        }
        homeServerAddressNotKept = stored.addressFailed
        return !stored.addressFailed && !stored.codeFailed
    }

    private static func homeServerCodeNotSavedText() -> String {
        tr("הקוד לא נשמר. נסו שוב.", "The code wasn’t saved. Try again.")
    }

    private func forgetHomeServerCheck() {
        homeServerCheck = nil
        homeServerCheckGeneration += 1
    }

    @discardableResult
    private func saveHomeServerAddress() -> Bool {
        let address = homeServerAddressDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        homeServerAddressDraft = address
        homeServerAddressLoaded = address
        forgetHomeServerCheck()
        let result = viewModel.storeHomeServerAddress(address)
        homeServerAddressNotKept = !result.written
        if result.changed {
            Task { await viewModel.restartForHomeServerAddress() }
        }
        return result.written
    }

    /// The button vanishes the moment it is pressed and the green line that
    /// replaces it is not announced, so the save is said, and VoiceOver
    /// focus goes to the field instead of falling to the top of the screen.
    private func saveHomeServerAddressAndSay() {
        let savedAddressBefore = viewModel.settings.homeServerAddress
        let pinBefore = viewModel.settings.homeServerCertificatePin
        let written = saveHomeServerAddress()
        let typed = homeServerAddressDraft
        let pin = HomeServer.announcementPin(typed: typed, saved: savedAddressBefore, pin: pinBefore)
        savedFieldFocus = .address
        announceAfterFocusMove {
            HomeServer.addressSaveOutcome(address: typed, pin: pin, writeFailed: !written)
        }
    }

    private func saveHomeServerCodeAndSay() {
        guard saveHomeServerCode() else { return }
        savedFieldFocus = .code
        announceAfterFocusMove { HomeServer.codeSavedText() }
    }

    /// VoiceOver reads the field that just took focus and drops an
    /// announcement posted at the same moment, so this one waits a moment
    /// and is queued behind that speech.
    private func announceAfterFocusMove(_ text: @escaping () async -> String) {
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            Announcement.post(await text())
        }
    }

    @discardableResult
    private func saveHomeServerCode() -> Bool {
        let code = homeServerCodeDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty else { return false }
        let saved = HomeServerCodeStore.save(code)
        homeServerCodeSaveFailed = !saved
        guard saved else { return false }
        homeServerCodeDraft = ""
        forgetHomeServerCheck()
        hasHomeServerCode = true
        Task { await viewModel.homeServerCodeChanged() }
        return true
    }

    /// A key is the only way sound reaches a cloud service, so it is saved
    /// only after a plain yes to sending it there (App Review guideline
    /// 5.1.2(i): name who gets the data and what, and ask first).
    private func askCloudConsent() {
        guard hasUnsavedCloudKey else { return }
        askingCloudConsent = true
    }

    private var hasUnsavedCloudKey: Bool {
        CloudKeyCheck.cleanedKey(cloudKeyDraft) != nil
    }

    /// A key pasted but not saved with Return or the button can't be kept
    /// without a yes to sending the audio to that service, and Settings
    /// closed dropping it without a word: she believed the cloud was set
    /// up while captions kept coming from the phone. Close asks the same
    /// question as the button: allowed, the key is saved and Settings
    /// closes; cancelled, it closes without the key.
    private func close() {
        if hasUnsavedCloudKey {
            closingAfterCloudConsent = true
            askingCloudConsent = true
        } else {
            closeStoringEntries(keyKept: true)
        }
    }

    /// Keep Settings open for a retry if either entry could not be stored.
    private func closeStoringEntries(keyKept: Bool) {
        if saveUnsavedEntries() {
            if keyKept { dismiss() }
        } else {
            keyAlsoNotKept = !keyKept
            entriesNotKeptAlert = true
        }
    }

    /// If the phone can't store the key, Settings stays open with the
    /// reason, also when Close asked, and VoiceOver hears it.
    private func allowAndSaveCloudKey() {
        let closing = closingAfterCloudConsent
        closingAfterCloudConsent = false
        let keyKept = saveCloudKey()
        if closing {
            closeStoringEntries(keyKept: keyKept)
        }
        if !keyKept {
            Announcement.post(tr("המפתח לא נשמר. נסו שוב.", "The key wasn’t saved. Try again."))
        }
    }

    private func saveCloudKey() -> Bool {
        guard let key = CloudKeyCheck.cleanedKey(cloudKeyDraft) else { return false }
        let saved = CloudKeyStore.save(key, for: viewModel.settings.cloudProvider)
        cloudKeySaveFailed = !saved
        guard saved else { return false }
        cloudKeyDraft = ""
        hasCloudKey = true
        cloudKeyCheck = nil
        cloudKeyCheckGeneration += 1
        let generation = cloudKeyCheckGeneration
        Task { await viewModel.cloudKeyChanged() }
        let provider = viewModel.settings.cloudProvider
        Task {
            let result = await CloudKeyCheck.result(for: provider, key: key, http: URLSessionCloudHTTP())
            guard generation == cloudKeyCheckGeneration, viewModel.settings.cloudProvider == provider, CloudKeyStore.read(for: provider) == key else { return }
            cloudKeyCheck = result
            UIAccessibility.post(notification: .announcement, argument: result.message)
        }
        return true
    }

    /// After the app starts again a saved key has no check yet: it is
    /// checked once when the section shows, so a key the service refuses
    /// says so instead of reading as a green "Key saved on the phone".
    private func checkSavedKeyIfUnchecked() async {
        let provider = viewModel.settings.cloudProvider
        guard cloudKeyCheck == nil, let key = CloudKeyStore.read(for: provider) else { return }
        let generation = cloudKeyCheckGeneration
        let result = await CloudKeyCheck.result(for: provider, key: key, http: URLSessionCloudHTTP())
        guard generation == cloudKeyCheckGeneration, viewModel.settings.cloudProvider == provider, CloudKeyStore.read(for: provider) == key else { return }
        cloudKeyCheck = result
        if result.refusesKey {
            UIAccessibility.post(notification: .announcement, argument: result.message)
        }
    }

    @ViewBuilder
    private func cloudKeyCheckLabel(_ result: CloudKeyCheck) -> some View {
        switch result {
        case .accepted:
            Label(result.message, systemImage: "checkmark.circle.fill")
                .foregroundStyle(OzenPalette.teal)
        case .rejected:
            Label(result.message, systemImage: "xmark.octagon.fill")
                .foregroundStyle(.readable(.red))
        case .noCredit:
            Label(result.message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.readable(.orange))
        case .unreachable:
            Label(result.message, systemImage: "wifi.exclamationmark")
                .foregroundStyle(.readable(.orange))
        }
    }

    // MARK: - Language

    private var appLanguageBinding: Binding<AppLanguage> {
        Binding(
            get: { viewModel.settings.appLanguage },
            set: { viewModel.setAppLanguage($0) }
        )
    }

    /// At the largest text sizes menuRow shows the label above the language
    /// in the row itself, so it doesn't need a second copy as a header.
    private var languageSection: some View {
        Section {
            menuRow(SettingsSection.appLanguage.title, selection: appLanguageBinding, value: appLanguageName(viewModel.settings.appLanguage)) {
                Text(appLanguageName(.system)).tag(AppLanguage.system)
                // Every other language by its own name, not by Hebrew or
                // English about it: a reader picks "العربية" by recognizing
                // it. Same order as the cases are declared in.
                ForEach(AppLanguage.allCases.filter { $0 != .system }, id: \.self) { language in
                    Text(appLanguageName(language)).tag(language)
                }
            }
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused($sectionFocus, equals: .appLanguage)
        } footer: {
            Text(tr("השפה של הכפתורים וההגדרות, לא של הכתוביות.", "The language of the buttons and settings, not of the captions."))
        }
    }

    private var spokenLanguageBinding: Binding<UILanguage> {
        Binding(
            get: { viewModel.settings.spokenLanguage },
            set: { language in Task { await viewModel.setSpokenLanguage(language) } }
        )
    }

    /// The language people around her speak, which every engine is given:
    /// each by the name it is spoken by, as the app language is chosen.
    private var spokenLanguageSection: some View {
        Section {
            menuRow(SettingsSection.spokenLanguage.title, selection: spokenLanguageBinding, value: viewModel.settings.spokenLanguage.spokenName) {
                ForEach(UILanguage.allCases, id: \.self) { language in
                    Text(language.spokenName).tag(language)
                }
            }
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused($sectionFocus, equals: .spokenLanguage)
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text(tr("השפה שמדברים בה סביבכם. הכתוביות נכתבות בשפה הזו.", "The language people around you speak. The captions are written in it."))
                // Amharic captions are mostly wrong for now: said
                // here rather than leave a deaf user leaning on captions
                // she can't check. As on Android.
                if let note = spokenLanguageNote {
                    Text(note)
                        .foregroundStyle(.readable(.orange))
                        .accessibilityIdentifier("spokenLanguageNote")
                }
            }
        }
        .announcing(spokenLanguageNote ?? "", whenTurningTrue: spokenLanguageNote != nil)
    }

    private var spokenLanguageNote: String? {
        SpokenLanguageNote.text(for: viewModel.settings.spokenLanguage)
    }

    private func appLanguageName(_ language: AppLanguage) -> String {
        language == .system ? tr("כמו בטלפון", "Same as the phone") : language.resolved(preferredLanguages: []).nativeName
    }

    // MARK: - Display

    private var displaySection: some View {
        Section {
            CaptionSizeControl(viewModel: viewModel, identifier: "settingsTextSize")
                .listRowInsets(EdgeInsets())
            SettingsThemePicker(selection: $viewModel.display.theme)
            Toggle(tr("טקסט מודגש", "Bold text"), isOn: $viewModel.display.boldText)
            Toggle(tr("הדגשת מספרים (שעות, כמויות ומספרי טלפון)", "Bold numbers (times, amounts, phone numbers)"), isOn: $viewModel.display.emphasizeNumbers)
        }
        .sensoryFeedback(.selection, trigger: viewModel.display.theme)
    }

    private var displayOptionsSection: some View {
        Section {
            Toggle(tr("הצגת שמות הדוברים", "Show speaker names"), isOn: $viewModel.display.showSpeakerNames)
            Toggle(tr("המסך לא נכבה בזמן ההאזנה", "Screen doesn’t turn off while listening"), isOn: $viewModel.display.keepScreenAwake)
            // The Hebrew says "while listening", as the row above does: in
            // "while captions are running", "while the captions" is one
            // ten-letter Hebrew word, and it broke before its last letter
            // beside the switch at the largest sizes on a 375-point phone.
            Toggle(tr("הסתרת הכפתורים בזמן ההאזנה", "Hide the buttons while captions are running"), isOn: $viewModel.display.autoHideControls)
            Toggle(tr("סימן שאלה ליד שורות שהמנוע לא בטוח בהן, ונקודות מתחת למילים שבספק", "Question mark next to lines the engine isn’t sure about, and dots under the doubtful words"), isOn: $viewModel.display.markUncertainLines)
            if viewModel.display.markUncertainLines, viewModel.settings.engine == .cloud {
                Text(tr("התמלול בענן לא מדווח כמה הוא בטוח, ולכן כשמשתמשים בו, שום דבר לא מסומן.", "Cloud transcription doesn’t report how sure it is, so with it nothing is marked."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Toggle(tr("כתוביות גם במסך הנעילה", "Captions on the lock screen too"), isOn: $viewModel.display.lockScreenCaptions)
            if viewModel.display.lockScreenCaptions && lockScreenBlocked {
                lockScreenBlockedNotice
            }
            Toggle(tr("VoiceOver מקריא שורות חדשות", "VoiceOver reads new lines aloud"), isOn: $viewModel.display.announceNewLines)
        } footer: {
            Text(tr("סימן שאלה ליד שורה אומר שייתכן שהיא לא נשמעה נכון. מספרים כמו שעה, כמות כדורים או מספר טלפון מודגשים בצבע אחר, כדי שלא יתפספסו. הקשה על סימן השאלה, או לחיצה ארוכה על כל שורה, מאפשרת לבקש שיחזרו עליה. כש־VoiceOver פועל, כל שורה שהסתיימה מוקראת או נשלחת לצג ברייל מעצמה. אחרי רבע שעה בלי דיבור המסך ננעל כרגיל, והכתוביות וההתראות ממשיכות. כשהכתוביות פועלות לבד, הכפתורים שבתחתית נעלמים אחרי כמה שניות כדי לא להסתיר את השורה החדשה; נגיעה במסך מחזירה אותם. השורות האחרונות מופיעות גם במסך הנעילה, בלי לפתוח את הנעילה, ולכן כל מי שמסתכל בטלפון יכול לקרוא אותן.", "A question mark next to a line means it may not have been heard correctly. Numbers like the time, a pill count, or a phone number are highlighted in another color so they aren’t missed. Tap the question mark, or press and hold any line, to ask for it to be repeated. When VoiceOver is on, every finished line is read aloud or sent to a braille display on its own. After a quarter hour without speech the screen locks as usual, and captions and alerts keep going. While captions are running on their own, the buttons at the bottom drop away after a few seconds so they don’t hide the new line; touching the screen brings them back. The last lines also appear on the lock screen without unlocking the phone; anyone looking at the phone can read them."))
        }
        .task(id: scenePhase) {
            // Again on coming back from the Settings app, as for notifications.
            guard scenePhase == .active else { return }
            lockScreenBlocked = !viewModel.lockScreenCaptionsAllowedBySystem
        }
    }

    private var lockScreenBlockedNotice: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(tr("האפשרות ״פעילויות בזמן אמת״ כבויה עבור אוזן בהגדרות הטלפון, ולכן הכתוביות לא יופיעו במסך הנעילה.", "Live Activities are turned off for Ozen in the phone’s settings, so captions won’t appear on the lock screen."), systemImage: "lock.slash.fill")
                .foregroundStyle(.readable(.red))
            Button(tr("פתיחת הגדרות הטלפון", "Open the phone’s settings")) {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    openURL(url)
                }
            }
        }
    }

    // MARK: - Alerts

    private var alertsSection: some View {
        Section {
            NavigationLink {
                KeywordAlertsView(viewModel: viewModel)
            } label: {
                Label {
                    SettingsValueLabel(
                        title: tr("מילים חשובות", "Important words"),
                        value: viewModel.keywordAlerts.isEmpty ? tr("אין", "None") : "\(viewModel.keywordAlerts.filter(\.isEnabled).count)"
                    )
                } icon: {
                    Image(systemName: "text.badge.star")
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("keywordAlertsRow")
            NavigationLink {
                SoundAlertsView(viewModel: viewModel)
            } label: {
                Label {
                    SettingsValueLabel(
                        title: tr("צלילים בבית", "Sounds at home"),
                        value: viewModel.soundAlertPreferences.isEnabled ? SoundAlertsView.floorName(viewModel.soundAlertPreferences.minimumImportance) : tr("כבוי", "Off")
                    )
                } icon: {
                    Image(systemName: "bell.badge")
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("soundAlertsRow")
            Toggle(isOn: Binding(
                get: { viewModel.notifyWhenInBackground },
                set: { enabled in
                    viewModel.notifyWhenInBackground = enabled
                    if enabled {
                        Task {
                            let allowed = await AlertNotifier.shared.requestAuthorization()
                            await refreshNotificationReach()
                            notificationsBlocked = !allowed || notificationReach?.allowed == false
                            viewModel.refreshNotificationsAllowed()
                        }
                    }
                }
            )) {
                Label(tr("התראה בטלפון כשהמסך כבוי", "Alert on phone when the screen is off"), systemImage: "iphone.radiowaves.left.and.right")
            }
            if viewModel.notifyWhenInBackground && !notificationsBlocked {
                LockScreenTestButton(onDenied: { notificationsBlocked = true })
            }
            if viewModel.notifyWhenInBackground && notificationsBlocked {
                VStack(alignment: .leading, spacing: 8) {
                    Label(blockedText, systemImage: "bell.slash.fill")
                        .foregroundStyle(.readable(.red))
                        .announcingEachChange(of: blockedText, alsoWhenFirstShown: true)
                    openNotificationSettingsButton
                }
            }
            if viewModel.notifyWhenInBackground, !notificationsBlocked, let notificationReach, notificationReach.limitedDelivery {
                let warning = AwayAlertsNotice.detail(for: notificationReach)
                VStack(alignment: .leading, spacing: 8) {
                    Label(warning, systemImage: "bell.badge.slash")
                        .foregroundStyle(.readable(.orange))
                        .announcingEachChange(of: warning, alsoWhenFirstShown: true)
                    openNotificationSettingsButton
                }
            }
            if viewModel.notifyWhenInBackground {
                Toggle(isOn: Binding(
                    get: { viewModel.quietHours.isEnabled },
                    set: { enabled in
                        var hours = viewModel.quietHours
                        hours.isEnabled = enabled
                        viewModel.quietHours = hours
                    }
                )) {
                    Label(tr("שעות שקט", "Quiet hours"), systemImage: "moon.zzz")
                }
                .accessibilityIdentifier("quietHoursToggle")
                if viewModel.quietHours.isEnabled {
                    Stepper(value: Binding(
                        get: { viewModel.quietHours.startHour },
                        set: { hour in
                            var hours = viewModel.quietHours
                            hours.startHour = hour
                            viewModel.quietHours = hours
                        }
                    ), in: 0...23) {
                        quietHoursRow(tr("מתחילות", "Starts"), hour: viewModel.quietHours.startHour)
                    }
                    Stepper(value: Binding(
                        get: { viewModel.quietHours.endHour },
                        set: { hour in
                            var hours = viewModel.quietHours
                            hours.endHour = hour
                            viewModel.quietHours = hours
                        }
                    ), in: 0...23) {
                        quietHoursRow(tr("מסתיימות", "Ends"), hour: viewModel.quietHours.endHour)
                    }
                    // An equal start and end is the whole day, deliberately; two
                    // equal hours on screen don't say that, and a doorbell stays
                    // silent in her pocket all day. VoiceOver reads only the hour
                    // a stepper lands on, so the warning is announced too.
                    Text(viewModel.quietHours.startHour == viewModel.quietHours.endHour
                         ? Self.allDayQuietHoursText
                         : tr("על צלילים דחופים, כמו אזעקה, עדיין תגיע התראה.", "Urgent sounds like a siren still alert."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("quietHoursFootnote")
                        .announcing(Self.allDayQuietHoursText, whenTurningTrue: viewModel.quietHours.startHour == viewModel.quietHours.endHour)
                }
            }
        } footer: {
            Text(FlashAlertsHint.after(tr("רטט והדגשה כשנאמרת מילה חשובה, והודעה בראש המסך כשנשמעים צלצול בדלת, טלפון, אזעקה ועוד. כשהטלפון בכיס או נעול, אותן התראות מגיעות כהתראות רגילות של הטלפון, ויש גם התראה אם הכתוביות נעצרו ולא חזרו לבד.", "Vibration and highlighting when an important word is said; a banner when a doorbell, phone, alarm, or other sound is heard. When the phone is in a pocket or locked, the same alerts arrive as a phone notification, plus a notification if captions stopped and didn’t come back on their own.")))
        }
        .task(id: scenePhase) {
            // Checked on opening and again on coming back from the
            // Settings app, where she may just have switched them on.
            guard scenePhase == .active else { return }
            await refreshNotificationReach()
            notificationsBlocked = notificationReach?.allowed == false
        }
    }

    private var blockedText: String {
        switch notificationReach {
        case .hidden?: NotificationReachText.hidden
        case .provisional?: NotificationReachText.provisional
        default: NotificationReachText.off
        }
    }

    private var openNotificationSettingsButton: some View {
        Button(tr("פתיחת הגדרות הטלפון", "Open the phone’s settings")) {
            if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                openURL(url)
            }
        }
    }

    private func refreshNotificationReach() async {
        notificationReach = await AlertNotifier.shared.reach()
    }

    // MARK: - Speech

    private var speechSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                SettingsValueLabel(
                    title: tr("מהירות דיבור", "Speech rate"),
                    value: NumberText.decimal(Double(viewModel.speechRate), places: 2),
                    emphasizesValue: true
                )
                .accessibilityHidden(true)
                Slider(value: $viewModel.speechRate, in: 0.2...0.7, step: 0.05)
                    .accessibilityLabel(tr("מהירות דיבור", "Speech rate"))
                    .accessibilityValue(SliderSpeech.speechRate(Double(viewModel.speechRate), in: Localization.language))
                    .accessibilityHint(SliderSpeech.speechRateHint(in: Localization.language))
                sliderEnds(tr("איטי", "Slow"), tr("מהיר", "Fast"))
            }
            Button {
                viewModel.speak(Self.voiceSample)
            } label: {
                Label(tr("השמעת דוגמה", "Play a sample"), systemImage: "speaker.wave.2")
            }
            // Without a voice for the app's language the sample is never
            // said; the line below says what to install.
            .disabled(!viewModel.canSay(Self.voiceSample))
            if !viewModel.hasVoiceForAppLanguage {
                Text(MissingVoiceHint.appLanguage(viewModel.uiLanguage.nativeName))
                    .font(.footnote)
                    .foregroundStyle(.readable(.orange))
            } else if viewModel.uiLanguage == .hebrew, !viewModel.hasHebrewVoice {
                Text(MissingVoiceHint.hebrew())
                    .font(.footnote)
                    .foregroundStyle(.readable(.orange))
            }
        } footer: {
            Text(tr("הכתוביות מושהות בזמן שהטלפון מדבר, וממשיכות לבד אחר כך.", "Captions pause while the phone is speaking, and resume on their own."))
        }
    }

    // MARK: - History

    private var historySection: some View {
        Section {
            NavigationLink {
                HistoryView(viewModel: viewModel, fromSettings: true)
            } label: {
                Label(tr("שיחות קודמות", "Previous conversations"), systemImage: "clock.arrow.circlepath")
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("historyRow")
        } footer: {
            Text(viewModel.saveHistory ? tr("השיחות נשמרות בטלפון.", "Conversations are saved on the phone.") : tr("שמירת שיחות כבויה.", "Saving conversations is off."))
        }
    }

    // MARK: - Vocabulary

    private var vocabularySection: some View {
        Section {
            NavigationLink {
                VocabularyView(viewModel: viewModel)
            } label: {
                Label {
                    SettingsValueLabel(
                        title: SettingsSection.vocabulary.title,
                        value: viewModel.vocabulary.isEmpty ? tr("הרשימה ריקה", "Empty") : "\(viewModel.vocabulary.count)"
                    )
                } icon: {
                    Image(systemName: SettingsSection.vocabulary.symbol)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("vocabularyRow")
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused($sectionFocus, equals: .vocabulary)
        } footer: {
            Text(tr("הרשימה עוזרת לכל המנועים לכתוב נכון את המילים שבה, למשל את השמות של בני המשפחה.", "Every engine gets the list as a hint, so family members’ names are spelled correctly."))
        }
    }

    // MARK: - Speakers

    private static var hideSpeakerTitle: String {
        tr("לא להציג בכתוביות את המילים של האדם הזה", "Don't caption this person")
    }

    private var speakerMergeExplanation: String {
        guard let mergeQuestion else { return "" }
        return Self.speakerMergeMessage(from: mergeQuestion.profile.id, into: mergeQuestion.target, profiles: viewModel.settings.speakerProfiles)
    }

    static func speakerMergeMessage(from id: UUID, into target: String, profiles: [SpeakerProfile]) -> String {
        let message = SavedPersonMerge.question(mergingInto: target).message
        let speakers = SavedSpeaker.grouping(profiles)
        guard let source = speakers.first(where: { $0.profileIDs.contains(id) }),
              let destination = speakers.first(where: { $0.name == target }),
              source.isHidden != destination.isHidden else { return message }
        return message + "\n\n" + hideSpeakerTitle + " — " + tr("כבוי", "Off")
    }

    static func speakerRemovalMessage(for name: String, profiles: [SpeakerProfile]) -> String {
        guard SavedSpeaker.grouping(profiles).contains(where: { $0.name == name && $0.isHidden }) else {
            return tr("כדי שיזוהו שוב בשמם, צריך להקליט את הקול שלהם מחדש.", "To be recognized by name again, their voice needs to be recorded again.")
        }
        return tr("המילים של האדם הזה עלולות להופיע שוב בכתוביות. כדי להסתיר אותן, צריך להקליט את הקול מחדש ולהפעיל את האפשרות ״%1״.", "Ozen may caption this person again. To hide their words, record their voice again and turn on “%1”.", args: ["\(hideSpeakerTitle)"])
    }

    private var hiddenSpeakerNote: String {
        tr("כשהאפשרות מופעלת, הכתוביות מתעכבות מעט בזמן זיהוי הקול. הזיהוי עלול לטעות.", "When this is on, captions wait briefly for a voice match. Ozen can mistake one voice for another.")
    }

    func speakerRecordingNote(for speaker: SavedSpeaker) -> String? {
        // HiddenVoiceGate requires the same print to have both the current
        // model's dimensions and a finite, nonzero squared length.
        for profile in viewModel.settings.speakerProfiles where profile.name == speaker.name {
            guard viewModel.pipeline.canRecognize(profile) else { continue }
            let squaredLength = profile.embedding.reduce(Float.zero) { $0 + $1 * $1 }
            if squaredLength > 0 && squaredLength.isFinite { return nil }
        }
        if speaker.isHidden {
            return tr("הקול הזה לא מזוהה. המילים עדיין עשויות להופיע בכתוביות. בחרו ״הוספת דובר״ והזינו שוב את אותו השם.", "This voice cannot be recognized. Their words may still appear. Choose “Add speaker” and use the same name.")
        }
        if viewModel.needsNewRecording(speaker) {
            return tr("נשמר בגרסה ישנה ולכן לא מזוהה. כדי לתקן, בחרו ״הוספת דובר״ והזינו שוב את אותו השם.", "Saved by an older version and not recognized. To fix: “Add speaker” with the same name.")
        }
        return tr("כדי שיזוהו שוב בשמם, צריך להקליט את הקול שלהם מחדש.", "To be recognized by name again, their voice needs to be recorded again.")
    }

    private func savedSpeakerRow(_ speaker: SavedSpeaker) -> some View {
        let recordingNote = speakerRecordingNote(for: speaker)
        let title = Self.hideSpeakerTitle
        return VStack(alignment: .leading, spacing: 4) {
            Button {
                renameText = speaker.name
                renamingProfile = viewModel.settings.speakerProfiles.first { $0.name == speaker.name }
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(speaker.name, systemImage: "person.wave.2")
                        if let recordingNote {
                            Text(recordingNote)
                                .font(.footnote)
                                .foregroundStyle(.readable(.orange))
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Image(systemName: "pencil")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary)
            .accessibilityHint(tr("הקישו כדי לשנות את השם", "Tap to change the name"))

            Toggle(isOn: Binding(
                get: { speaker.isHidden },
                set: { viewModel.setSpeakerHidden($0, named: speaker.name) }
            )) {
                Text(title)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(minHeight: 44)
            .disabled(recordingNote != nil && !speaker.isHidden)
            .accessibilityLabel(Text(verbatim: "\u{2068}\(speaker.name)\u{2069} — \(title)"))
            .accessibilityHint(recordingNote ?? hiddenSpeakerNote)
            .accessibilityIdentifier("hideSpeakerToggle-\(speaker.name)")
        }
        .accessibilityElement(children: .contain)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button {
                pendingSpeakerRemoval = speaker.name
            } label: {
                Label(tr("מחיקה", "Delete"), systemImage: "trash")
            }
            .tint(.red)
        }
    }

    private var speakersSection: some View {
        Section {
            ForEach(SavedSpeaker.grouping(viewModel.settings.speakerProfiles)) { speaker in
                savedSpeakerRow(speaker)
            }
            if !viewModel.settings.speakerProfiles.isEmpty {
                Text(hiddenSpeakerNote)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                showingEnrollment = true
            } label: {
                Label(tr("הוספת דובר", "Add speaker"), systemImage: "plus.circle")
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("addSpeakerButton")
            Button {
                showingRecordingImporter = true
            } label: {
                HStack {
                    Label(tr("הוספה מהקלטות קיימות", "Add from existing recordings"), systemImage: "waveform.badge.plus")
                    if viewModel.importingRecordings {
                        Spacer()
                        busyIndicator.accessibilityHidden(true)
                    }
                }
            }
            .disabled(viewModel.importingRecordings || viewModel.recordingImport != nil)
            .accessibilityValue(viewModel.importingRecordings ? tr("רק רגע", "Just a moment") : "")
            .accessibilityIdentifier("importRecordingsButton")
            if hasDamagedCopy { damagedCopyRows }
        } footer: {
            Text(tr("דובר שמור מזוהה בשמו כבר מהמשפט הראשון. אפשר גם ללחוץ לחיצה ארוכה על שורה בכתוביות, לבחור ״מי מדבר?״ ולתת שם אחרי שהאדם כבר דיבר. בהוספה מהקלטות, כל קובץ נשמר תחת השם שבשם הקובץ: ״סבתא 1״ ו״סבתא 2״ הן שתי הקלטות של סבתא. בכל קובץ צריך לדבר רק אדם אחד.", "A saved speaker is recognized by name from the first sentence. You can also press and hold a line in the captions, choose “Who is speaking?”, and give a name after the person has already spoken. When adding from recordings, each file is saved under the name in its file name: “Grandma 1” and “Grandma 2” are two recordings of Grandma. Only one person should speak in each file."))
        }
    }

    @ViewBuilder
    private var damagedCopyRows: some View {
        let title = tr("מחיקת עותק ההגדרות הפגום", "Delete damaged settings copy")
        Button(role: .destructive) {
            confirmingDamagedCopyDelete = true
        } label: {
            Label(title, systemImage: "trash")
        }
        .disabled(deletingDamagedCopy)
        .accessibilityIdentifier("deleteDamagedCopyButton")
        .confirmationDialog(title, isPresented: $confirmingDamagedCopyDelete, titleVisibility: .visible) {
            Button(tr("מחיקה", "Delete"), role: .destructive, action: deleteDamagedCopy)
            Button(tr("ביטול", "Cancel"), role: .cancel) {}
        } message: {
            Text(tr("העותק עשוי להכיל שמות וטביעות קול. מחיקתו לא תשנה את ההגדרות הנוכחיות. לא ניתן לבטל את המחיקה.", "The copy may contain names and voice prints. Deleting it won’t change your current settings. This can’t be undone."))
        }
        if damagedCopyDeleteFailed {
            Text(damagedCopyDeleteFailedMessage)
                .font(.footnote)
                .foregroundStyle(.readable(.red))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var damagedCopyDeleteFailedMessage: String {
        tr("לא ניתן למחוק את העותק. אפשר לנסות שוב.", "Couldn’t delete the copy. Try again.")
    }

    private func deleteDamagedCopy() {
        deletingDamagedCopy = true
        damagedCopyDeleteFailed = false
        Task {
            if await viewModel.deleteDamagedSettingsCopy() {
                hasDamagedCopy = false
            } else {
                damagedCopyDeleteFailed = true
                Announcement.post(damagedCopyDeleteFailedMessage)
            }
            deletingDamagedCopy = false
        }
    }

    // MARK: - Behaviour

    private var behaviourSection: some View {
        Section {
            Toggle(tr("רטט כשמישהו מתחיל לדבר אחרי שקט", "Vibrate when someone starts talking after silence"), isOn: $viewModel.hapticOnSpeechResume)

            VStack(alignment: .leading, spacing: 8) {
                SettingsValueLabel(
                    title: tr("רגישות הפרדת דוברים", "Speaker separation sensitivity"),
                    value: NumberText.decimal(Double(viewModel.speakerSimilarityThreshold), places: 2),
                    emphasizesValue: true
                )
                .accessibilityHidden(true)
                // Steps of 0.05 rather than 0.01: 15 swipes from end to
                // end instead of 75, and the usual value is one of them.
                Slider(value: $viewModel.speakerSimilarityThreshold, in: SliderSpeech.speakerSeparationRange, step: SliderSpeech.speakerSeparationStep)
                    .accessibilityLabel(tr("רגישות הפרדת דוברים", "Speaker separation sensitivity"))
                    .accessibilityValue(SliderSpeech.speakerSeparation(Double(viewModel.speakerSimilarityThreshold), in: Localization.language))
                    // The "more merging / more separating" ends are hidden
                    // from VoiceOver with the rest of the row's labels.
                    .accessibilityHint(tr("ערך נמוך מאחד קולות, וערך גבוה מפריד ביניהם.", "Lower merges voices, higher keeps them apart."))
                sliderEnds(tr("מאחד יותר", "More merging"), tr("מפריד יותר", "More separating"))
                if abs(viewModel.speakerSimilarityThreshold - AppSettings.default.speakerSimilarityThreshold) > 0.005 {
                    Button(tr("חזרה להגדרה הרגילה", "Back to the usual setting")) {
                        viewModel.speakerSimilarityThreshold = AppSettings.default.speakerSimilarityThreshold
                    }
                }
            }
        } header: {
            heading(.behavior)
        } footer: {
            Text(tr("אם האפליקציה ממציאה ״דובר 3״ לאדם שכבר דיבר, הזיזו לכיוון ״מאחד יותר״. אם היא מאחדת שני אנשים, הזיזו לכיוון ״מפריד יותר״.", "If the app invents “Speaker 3” for someone who already spoke, move toward “More merging”. If it merges two people, move toward “More separating”."))
        }
    }

    // MARK: - Siri

    private var siriSection: some View {
        Section {
            // iOS words its tip in Siri's own language, which Ozen can't
            // read: in an English Ozen the test phone's tip still said the
            // Hebrew command, even with every phrase translated. The lines
            // below say the same in Ozen's language.
            if viewModel.uiLanguage == .hebrew {
                SiriTipView(intent: StartCaptionsIntent())
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(tr("״היי Siri, התחל כתוביות באוזן״", "Hey Siri, start captions in Ozen"))
                Text(tr("״היי Siri, עצור כתוביות באוזן״", "Hey Siri, stop captions in Ozen"))
                Text(tr("״היי Siri, תגיד באוזן״ (Siri תשאל מה להגיד)", "Hey Siri, say with Ozen (Siri then asks what to say)"))
            }
            .font(.callout)
            ShortcutsLink()
        } header: {
            heading(.shortcuts)
        } footer: {
            if #available(iOS 18.0, *) {
                // The Control Center button (StartCaptionsControl) is only
                // found by someone who knows to look for it.
                let hebrewName = tr("אוזן", "Ozen", in: .hebrew)
                Text(tr("הפקודות עובדות גם ממסך הנעילה, וגם באוטומציות של אפליקציית ״קיצורים״. יש גם כפתור ״התחלת כתוביות״ למרכז הבקרה או לתחתית מסך הנעילה, במקום הפנס או המצלמה: לחיצה ארוכה על מקום ריק במרכז הבקרה, ואז חיפוש ״%2״ או ״%1״.", "The commands also work from the lock screen, and in automations in the Shortcuts app. There’s also a “Start captions” button for Control Center or the bottom of the lock screen, instead of the flashlight or camera: long-press an empty spot in Control Center, then search for “%1” or “%2”.", args: ["Ozen", "\u{2068}\(hebrewName)\u{2069}"]))
            } else {
                Text(tr("הפקודות עובדות גם ממסך הנעילה, וגם באוטומציות של אפליקציית ״קיצורים״.", "The commands also work from the lock screen, and in automations in the Shortcuts app."))
            }
        }
    }

    // MARK: - Maintenance

    private var maintenanceSection: some View {
        Section {
            NavigationLink {
                DiagnosticsView(viewModel: viewModel)
            } label: {
                Label(tr("אבחון", "Diagnostics"), systemImage: "stethoscope")
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("diagnosticsRow")
            Button {
                confirmingWalkthrough = true
            } label: {
                Label(tr("להציג שוב את ההסבר הראשוני", "Show the initial walkthrough again"), systemImage: "questionmark.circle")
            }
            .confirmationDialog(tr("להציג שוב את ההסבר הראשוני?", "Show the initial walkthrough again?"), isPresented: $confirmingWalkthrough, titleVisibility: .visible) {
                Button(tr("להציג", "Show it")) {
                    viewModel.showOnboardingAgain()
                }
                Button(tr("ביטול", "Cancel"), role: .cancel) {}
            } message: {
                Text(tr("הכתוביות ייעצרו עד סוף ההסבר.", "Captions stop until the walkthrough ends."))
            }
            Button(role: .destructive) {
                clearQuestion = viewModel.clearQuestion
            } label: {
                Label(tr("ניקוי הכתוביות מהמסך", "Clear captions from the screen"), systemImage: "trash")
            }
        }
    }

    // MARK: - About

    private var aboutSection: some View {
        Section {
            SettingsValueLabel(title: tr("נוצר על ידי", "Made by"), value: viewModel.settings.creditLine)
                .accessibilityElement(children: .combine)
            SettingsValueLabel(title: tr("גרסה", "Version"), value: Self.versionString)
                .accessibilityElement(children: .combine)
            if let expiresAt = InstallExpiryStatus.shared.expiresAt {
                // Installed with a free Apple ID: when it has to be
                // installed again, for whoever does that.
                SettingsValueLabel(title: tr("ההתקנה תקפה עד", "Install valid until"), value: expiresAt.formatted(inAppLanguage: .abbreviated, time: .shortened))
                    .accessibilityElement(children: .combine)
            }
            Link(destination: Self.privacyPolicyURL) {
                Label(tr("מדיניות הפרטיות", "Privacy policy"), systemImage: "hand.raised")
            }
            Link(destination: URL(string: "https://github.com/arbelonson-source/ozen")!) {
                Label(tr("קוד המקור ב־GitHub", "Source code on GitHub"), systemImage: "chevron.left.forwardslash.chevron.right")
            }
            Link(destination: URL(string: "https://github.com/argmaxinc/argmax-oss-swift")!) {
                Label(tr("WhisperKit (MIT) — מנוע Whisper", "WhisperKit (MIT) — Whisper engine"), systemImage: "shippingbox")
            }
        } footer: {
            Text(tr("אוזן היא תוכנה חופשית בקוד פתוח (AGPL-3.0): כל עותק שלה חייב להישאר חופשי ופתוח. אלא אם בחרתם אחרת למעלה, כל העיבוד נעשה בטלפון ושום דבר לא נשלח החוצה.", "Ozen is free, open-source software (AGPL-3.0): every copy of it has to stay free and open. Unless you chose otherwise above, all processing happens on the phone and nothing is sent out."))
        }
    }

    /// The website's policy covers the app as well as the site; Apple wants
    /// it reachable from inside the app (guideline 5.1.1(i)).
    static var privacyPolicyURL: URL {
        URL(string: Localization.language == .hebrew ? "https://ozen.live/he/privacy.html" : "https://ozen.live/privacy.html")!
    }

    static var versionString: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    private func quietHoursRow(_ title: String, hour: Int) -> some View {
        SettingsValueLabel(title: title, value: Self.hourLabel(hour))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .accessibilityElement(children: .combine)
    }

    private static var allDayQuietHoursText: String {
        tr("כששעות השקט מתחילות ומסתיימות באותה שעה, הן נמשכות כל היום. על צלילים דחופים, כמו אזעקה, עדיין תגיע התראה.", "Starting and ending at the same hour, quiet hours last all day. Urgent sounds like a siren still alert.")
    }

    private static func hourLabel(_ hour: Int) -> String {
        String(format: "%02d:00", hour)
    }
}

/// Scrolls once the Form has laid out: straight away, the rows below the
/// first screen don't exist yet and the scroll does nothing.
private struct ScrollsToFocus: ViewModifier {
    let focus: SettingsView.Focus?
    let proxy: ScrollViewProxy
    @Binding var handled: Bool
    /// Straight to the section, without a long animated scroll, as History
    /// and the caption screen do.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.task {
            guard let focus, !handled else { return }
            try? await Task.sleep(for: .milliseconds(350))
            // A menu jump takes priority, including on return from a child page.
            guard !Task.isCancelled, !handled else { return }
            handled = true
            withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(focus, anchor: .center) }
        }
    }
}

struct SettingsValueLabel: View {
    let title: String
    let value: String
    var emphasizesValue = false
    var alternatives: [String] = []
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    // Keep a slider or the color samples still as longer values appear.
    private func detail(alignment: Alignment) -> some View {
        Group {
            if alternatives.isEmpty {
                Text(value)
            } else {
                ZStack(alignment: alignment) {
                    ForEach(alternatives.indices, id: \.self) { index in
                        Text(alternatives[index])
                            .hidden()
                            .accessibilityHidden(true)
                    }
                    Text(value)
                }
            }
        }
        .monospacedDigit()
        .fontWeight(emphasizesValue ? .semibold : nil)
        .foregroundStyle(emphasizesValue ? .primary : .secondary)
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
            detail(alignment: .topLeading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            stacked
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title).fixedSize()
                    Spacer(minLength: 0)
                    detail(alignment: .trailing).fixedSize()
                }
                stacked
            }
        }
    }
}

struct CaptionSizeControl: View {
    @Bindable var viewModel: LiveCaptionViewModel
    let identifier: String
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.colorSchemeContrast) private var contrast
    private var previewTheme: CaptionTheme { CaptionTheme(viewModel.display.theme, system: systemScheme, contrast: contrast) }

    private func sizeLabel(large: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: large ? "textformat.size.larger" : "textformat.size.smaller")
                .font(large ? .title2 : .body)
            if large { Text("\(Int(viewModel.display.fontSize))").font(.callout.monospacedDigit()) }
        }
        .foregroundStyle(OzenPalette.ink)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // With a number in it, so the number switch below shows
            // what it does right here.
            Text(
                caption: tr("שלום סבתא, נגיע בשש עם שלושה ילדים.", "Hello, Grandma, we’ll arrive at six with three kids."),
                emphasizingNumbers: viewModel.display.emphasizeNumbers,
                languageCode: Localization.language.speechVoiceCode,
                size: viewModel.display.fontSize,
                numberColor: previewTheme.numberText,
                boxingNumbers: previewTheme.boxesNumbers
            )
                .font(.system(size: viewModel.display.fontSize, weight: viewModel.display.boldText ? .bold : .medium))
                .boxingNumbers(previewTheme.boxesNumbers, color: previewTheme.numberText, fontSize: viewModel.display.fontSize)
                .multilineTextAlignment(.leading)
                .lineSpacing(viewModel.display.fontSize * 0.15)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 104, alignment: .leading)
                .padding(.horizontal, 22)
                .padding(.vertical, 18)
                .background(previewTheme.background)
                .foregroundStyle(previewTheme.text)
            VStack(spacing: 4) {
                Slider(
                    value: $viewModel.display.fontSize,
                    in: DisplayPreferences.minimumFontSize...DisplayPreferences.maximumFontSize,
                    step: 2
                ) {
                    Text(tr("גודל טקסט", "Text size"))
                } minimumValueLabel: {
                    sizeLabel(large: false)
                } maximumValueLabel: {
                    sizeLabel(large: true)
                }
                .frame(minHeight: 44)
                .accessibilityValue(SliderSpeech.textSize(viewModel.display.fontSize, in: Localization.language))
                .accessibilityHint(SliderSpeech.textSizeHint(in: Localization.language))
                .accessibilityIdentifier(identifier)
                // A pinch on the caption screen changes this too, and one
                // made by accident had no quick way back. The usual size is
                // the one that follows the phone's own text size.
                if Int(viewModel.display.fontSize) != Int(DisplayPreferences.fontSize(followingBodySize: viewModel.phoneBodySize)) {
                    Button(tr("חזרה לגודל הרגיל", "Back to the usual size")) {
                        viewModel.display.fontSizeChosen = false
                    }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("resetFontSizeButton")
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 10)
        }
        .background(OzenPalette.card)
        .clipShape(.rect(cornerRadius: 22, style: .continuous))
    }
}
