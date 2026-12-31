import SwiftUI
import UniformTypeIdentifiers
import OzenKit

/// Past conversations: searchable list, full read-back, share as text,
/// delete. Everything stays on the phone.
struct HistoryView: View {
    @Bindable var viewModel: LiveCaptionViewModel
    var fromSettings = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var query = ""
    @FocusState private var searchPresented: Bool
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric private var searchSize: CGFloat = 18
    @State private var illustratedSearch = false
    @State private var loadedQuery: String?
    @State private var sessions: [TranscriptSessionSummary] = []
    @State private var damagedDates: [TimeInterval]?
    @State private var totalSize: Int64 = 0
    @State private var hasPendingAudioDeletion = false
    @State private var loadGeneration = 0
    @State private var confirmingDeleteAll = false
    /// A shorter keep-for choice that would delete conversations already
    /// saved, waiting for a yes.
    @State private var pendingRetention: HistoryRetention?
    @State private var deleteFailed = false
    /// A conversation swiped away, waiting for a yes: a slip while
    /// scrolling shouldn't delete a named or starred one for good.
    @State private var pendingDeletion: TranscriptSessionSummary?
    /// "What did I talk about with Ronit": a name that was never said aloud
    /// can't be found by the free-text search, so filtering by who was
    /// there is a separate, composable way in.
    @State private var speakerFilter: String?
    @State private var choosingRecording = false
    @State private var openingRecording = false
    @State private var transcribing: TranscribeRecordingModel?
    @State private var recordingProblem: String?
    @State private var exportSkipped = 0
    @State private var unreadable = 0

    private var search: HistorySearch {
        HistorySearch(query: query, speaker: speakerFilter, loadedQuery: loadedQuery)
    }

    private var historyActions: some View {
        Section {
            if sessions.contains(where: { $0.starredCount > 0 }) {
                starredRow
            }
            Button {
                choosingRecording = true
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tr("המרת הקלטה לטקסט", "Transcribe a recording"))
                            .font(.body.weight(.medium))
                            .foregroundStyle(OzenPalette.teal)
                        Text(tr("הודעה קולית, הרצאה או סרטון. ההקלטה נשארת בטלפון.", "A voice note, lecture or video. The recording stays on this phone."))
                            .font(.footnote)
                            .foregroundStyle(.readable(.secondary))
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    if openingRecording && !reduceMotion {
                        ProgressView()
                    } else {
                        Image(systemName: openingRecording ? "hourglass" : "waveform")
                            .foregroundStyle(OzenPalette.teal)
                    }
                }
            }
            .disabled(openingRecording)
            .accessibilityValue(openingRecording ? tr("ההקלטה נפתחת", "Opening the recording") : "")
            .accessibilityIdentifier("transcribeRecordingRow")
        }
    }

    /// Opening copies the file, which for a long video or one still in
    /// iCloud takes a while; a second tap meanwhile would copy it twice.
    private func openRecording(_ url: URL) async {
        guard !openingRecording else { return }
        openingRecording = true
        defer { openingRecording = false }
        do {
            let file = try await RecordingFiles.open(url)
            transcribing = TranscribeRecordingModel(file: file, host: LiveRecordingHost(viewModel: viewModel), onSaved: { reload() })
        } catch {
            recordingProblem = FileTranscriptionProblem.couldNotRead.message
        }
    }

    private var savingDisclosure: Bool? {
        guard !sessions.isEmpty, viewModel.saveHistory, viewModel.historySaveFailure == nil else { return false }
        // Keep automatic deletion visible when space allows.
        return viewModel.historyRetention == .forever ? true : nil
    }

    private var savingSection: some View {
        HistorySection(
            title: tr("שמירת שיחות", "Saving conversations"),
            disclosureID: "historySavingDisclosure",
            showsHeading: false,
            disclosureOverride: savingDisclosure
        ) {
            Toggle(tr("שמירת שיחות", "Save conversations"), isOn: $viewModel.saveHistory)
            retentionRow.disabled(damagedDates == nil)
        } footer: {
            Text(Self.savingFooter(saving: viewModel.saveHistory, size: ModelManagerView.format(bytes: totalSize), retention: viewModel.historyRetention))
        }
    }

    /// Its own section, so the saving section's disclosure can't hide it.
    @ViewBuilder
    private var expiryFailureSection: some View {
        if viewModel.historyStore.lastAutomaticExpiryFailed {
            Section {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tr("המחיקה נכשלה", "Deletion failed"))
                            .font(.body.weight(.medium))
                        Text(tr("מה שלא נמחק עדיין שמור בטלפון. אפשר לנסות שוב.", "What wasn’t deleted is still saved on the phone. You can try again."))
                            .font(.footnote)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                }
                .foregroundStyle(.readable(.red))
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// A menu button holds one line, so at the largest text sizes its value
    /// was cut to the first and last letters. There the row opens a page
    /// with the choices and shows the value wrapped under its name, as in
    /// Settings.
    @ViewBuilder
    private var retentionRow: some View {
        let title = tr("מחיקה אוטומטית", "Automatic deletion")
        let picker = Picker(title, selection: retentionChoice) {
            ForEach(HistoryRetention.allCases, id: \.self) { retention in
                Text(Self.name(for: retention)).tag(retention)
            }
        }
        if dynamicTypeSize.isAccessibilitySize {
            NavigationLink {
                Form {
                    picker
                        .pickerStyle(.inline)
                        .labelsHidden()
                }
                .navigationTitle(title)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                    Text(Self.name(for: viewModel.historyRetention))
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
        } else {
            picker
        }
    }

    static func separateClipsNote() -> String {
        tr("אפשר למחוק בנפרד קטעי קול שנשמרו בסימון בעיה דרך הגדרות ← אבחון.", "You can delete sound clips from marked problems separately in Settings → Diagnostics.")
    }

    /// Said before Delete all: it takes the conversations the footer promises
    /// to keep, and can't be undone.
    static func deleteAllMessage(unreadable: Int = 0) -> String {
        let message = tr("כל השיחות השמורות יימחקו, גם אלה עם שורה מסומנת או עם שם, וגם השיחה הנוכחית. גם קטעי קול ושורות כתוביות שנשמרו בסימון בעיה יימחקו. אי אפשר לבטל את זה.", "This deletes every saved conversation, including those with a starred line or a name, and the current one. It also deletes sound clips and caption lines from marked problems. This can’t be undone.")
        guard unreadable > 0 else { return message }
        return tr("גם שיחות שלא ניתן לקרוא יימחקו, כולל שיחות שנשמרו בגרסה חדשה יותר.", "Unreadable conversations will be deleted, even those saved by a newer version.") + "\n\n" + message
    }

    /// Right under the switch, so with the switch off it must not say
    /// conversations are being saved.
    static func savingFooter(saving: Bool, size: String, retention: HistoryRetention) -> String {
        let base = saving
            ? tr("השיחות נשמרות בטלפון הזה (%1), וגם בגיבוי שלו ל־iCloud או למחשב כשהגיבוי פועל. אפשר למחוק אותן בכל רגע.", "Conversations are saved on this phone (%1), and in its iCloud or computer backup when that is on. They can be deleted anytime.", args: ["\(size)"])
            : tr("שיחות חדשות לא נשמרות. השיחות שכבר נשמרו נשארות בטלפון הזה (%1), וגם בגיבוי שלו ל־iCloud או למחשב כשהגיבוי פועל. אפשר למחוק אותן בכל רגע.", "New conversations are not being saved. Those saved before stay on this phone (%1), and in its iCloud or computer backup when that is on. They can be deleted anytime.", args: ["\(size)"])
        guard retention != .forever else { return base }
        return base + tr(" שיחות עם שורה מסומנת או עם שם נשמרות תמיד.", " Conversations with a starred line or a name are always kept.")
    }

    /// A conversation that fell on today's date a year or more ago,
    /// surfaced without her having to remember it happened or scroll back
    /// to find it.
    private var onThisDaySection: some View {
        let now = Date().timeIntervalSince1970
        let matches = Array(OnThisDay.matches(in: sessions, now: now, utcOffsetSeconds: HistoryDays.localOffset).prefix(3))
        return Group {
            if !matches.isEmpty {
                Section {
                    ForEach(matches) { session in
                        sessionLink(session, showsDate: true)
                    }
                } header: {
                    HistoryHeading(title: tr("בתאריך הזה בשנים קודמות", "On this date in earlier years"))
                }
            }
        }
    }

    // `.badge` beside a wrapping title squeezed the title until its Hebrew
    // words broke into single letters at accessibility sizes.
    private var starredRowLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout())
    }

    private var starredRow: some View {
        NavigationLink {
            StarredLinesView(viewModel: viewModel, onHistoryChanged: reload)
        } label: {
            starredRowLayout {
                Label {
                    Text(tr("שורות מסומנות", "Starred lines"))
                } icon: {
                    Image(systemName: "star.fill").foregroundStyle(.readable(.yellow))
                }
                if !dynamicTypeSize.isAccessibilitySize { Spacer() }
                Text("\(sessions.reduce(0) { $0 + $1.starredCount })")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("starredLinesRow")
    }

    /// Under "today", "yesterday", a weekday or a date: "what the doctor
    /// said on Tuesday" is found by the day, not by reading every date.
    @ViewBuilder
    private var conversationsSection: some View {
        let days = sessionDays
        if days.isEmpty {
            Section {
                emptyConversations
                    .listRowBackground(Color.clear)
            } header: {
                if search.showsAll {
                    HistoryHeading(title: tr("שיחות", "Conversations"))
                }
            }
        }
        ForEach(days) { day in
            Section {
                ForEach(day.sessions) { session in
                    sessionLink(session)
                }
            } header: {
                Text(day.title)
                    .font(.title3.bold())
                    .textCase(nil)
                    .foregroundStyle(OzenPalette.ink)
                    .accessibilityAddTraits(.isHeader)
                    .listRowInsets(EdgeInsets(top: 8, leading: 6, bottom: 10, trailing: 6))
            }
        }
    }

    private var emptySymbol: String {
        if unreadable > 0 { return "exclamationmark.triangle" }
        return viewModel.saveHistory ? "bubble.left.and.bubble.right" : "pause.circle"
    }

    private var emptyConversations: some View {
        VStack(spacing: 8) {
            if search.showsAll {
                Image(systemName: emptySymbol)
                    .font(.title)
                    .foregroundStyle(unreadable > 0 ? OzenPalette.amber : OzenPalette.teal)
                    .accessibilityHidden(true)
            } else {
                HistorySearchIllustration(settled: $illustratedSearch, hasSpeaker: speakerFilter != nil)
            }
            Text(emptyConversationsMessage)
                .font(.body.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
            if !search.showsAll {
                Button {
                    speakerFilter = nil
                    query = ""
                    searchPresented = false
                } label: {
                    Text(tr("הצגת כל השיחות", "Show all conversations"))
                        .font(.headline)
                        .foregroundStyle(OzenPalette.teal)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                        .frame(minHeight: 44)
                        .background(OzenPalette.teal.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, search.showsAll ? 12 : 4)
    }

    private var emptyConversationsMessage: String {
        if search.showsAll, sessions.isEmpty, let notice = TranscriptHistoryStore.exportAllSkippedNotice(unreadable) {
            return notice
        }
        return Self.emptyConversationsMessage(query: search.query, speakerFilter: speakerFilter, saving: viewModel.saveHistory)
    }

    /// With saving off, "yet" promised conversations that won't come.
    static func emptyConversationsMessage(query: String, speakerFilter: String?, saving: Bool) -> String {
        if !query.isEmpty { return tr("לא נמצא כלום עבור ״%1״.", "Nothing found for “%1”.", args: ["\(query)"]) }
        if let speakerFilter { return tr("אין שיחות עם %1.", "No conversations with %1.", args: ["\(speakerFilter)"]) }
        guard saving else { return tr("שמירת שיחות כבויה.", "Saving conversations is off.") }
        return tr("עדיין אין שיחות שמורות.", "No saved conversations yet.")
    }

    /// Tapping a name above filters to conversations with that person in
    /// them, composing with a text search already in progress.
    private var filteredSessions: [TranscriptSessionSummary] {
        search.results(in: sessions)
    }

    @ViewBuilder
    private var speakerFilterSection: some View {
        let topSpeakers = search.speakers(in: sessions)
        if !topSpeakers.isEmpty {
            Section {
                ScrollViewReader { scroller in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(topSpeakers, id: \.self) { name in
                                speakerChip(name)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .onChange(of: speakerFilter) { _, name in
                        if let name { scroller.scrollTo(name) }
                    }
                }
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
        }
    }

    private func speakerChip(_ name: String) -> some View {
        let isSelected = speakerFilter == name
        return Button {
            speakerFilter = isSelected ? nil : name
        } label: {
            HStack(spacing: 6) {
                if isSelected { Image(systemName: "checkmark").accessibilityHidden(true) }
                Text(name)
            }
            .font(.subheadline.weight(isSelected ? .semibold : .regular))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(minWidth: 44)
            .background(isSelected ? OzenPalette.tealFill : OzenPalette.card, in: Capsule())
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var sessionDays: [HistoryDay] {
        HistoryDays.grouped(
            filteredSessions, now: Date().timeIntervalSince1970,
            preservingOrder: !search.query.isEmpty, utcOffsetSeconds: HistoryDays.localOffset
        )
    }

    private func sessionLink(_ session: TranscriptSessionSummary, showsDate: Bool = false) -> some View {
        NavigationLink {
            HistoryDetailView(viewModel: viewModel, sessionID: session.id, searchQuery: search.query, onHistoryChanged: reload)
        } label: {
            SessionRow(
                session: session,
                languageCode: session.languageCode(orCurrent: viewModel.settings.languageCode),
                showsDate: showsDate,
                isSearchResult: !search.query.isEmpty
            )
        }
        .listRowBackground(OzenPalette.card)
        .listRowInsets(EdgeInsets(top: 10, leading: 18, bottom: 10, trailing: 16))
        .listRowSeparatorTint(OzenPalette.line)
        .accessibilityIdentifier("conversationRow")
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            // No destructive role: that role animates the row away
            // before the question is even answered.
            Button {
                pendingDeletion = session
            } label: {
                Label(tr("מחיקה", "Delete"), systemImage: "trash")
            }
            .tint(.red)
        }
    }

    private func delete(_ session: TranscriptSessionSummary) {
        do {
            try viewModel.deleteConversation(id: session.id)
        } catch {
            viewModel.noteDeleteFailure(error)
            deleteFailed = true
        }
        reload()
    }

    @ViewBuilder private var exportNotice: some View {
        if let notice = TranscriptHistoryStore.exportAllSkippedNotice(exportSkipped) {
            HStack {
                Text(notice).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(tr("סגירה", "Close")) { exportSkipped = 0 }
            }
            .padding()
            .background(OzenPalette.card)
        }
    }

    private var header: some View {
        VStack(spacing: 14) {
            HStack(spacing: 6) {
                if fromSettings {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.backward")
                            .font(.headline)
                            .foregroundStyle(OzenPalette.teal)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("historyBack")
                    .accessibilityLabel(tr("חזרה", "Back"))
                    .keyboardShortcut(.cancelAction)
                }
                SheetHeading(title: tr("היסטוריה", "History")) {
                    historyTools.labelStyle(.iconOnly)
                    if !fromSettings { SheetClose { dismiss() } }
                }
            }
            .padding(.leading, 4)
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(OzenPalette.soft)
                    .accessibilityHidden(true)
                let prompt = tr("חיפוש במה שנאמר", "Search what was said")
                ZStack(alignment: .leading) {
                    if query.isEmpty {
                        Text(prompt)
                            .foregroundStyle(OzenPalette.soft)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityHidden(true)
                            .allowsHitTesting(false)
                    }
                    TextField(prompt, text: $query, prompt: Text(""))
                        .accessibilityLabel(prompt)
                        .accessibilityAddTraits(.isSearchField)
                        .focused($searchPresented)
                        .submitLabel(.search)
                        .onSubmit { searchPresented = false }
                }
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(OzenPalette.soft)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel(tr("ניקוי", "Clear"))
                }
            }
            .font(.system(size: searchSize))
            .padding(.horizontal, 16)
            .frame(minHeight: 50)
            .contentShape(Rectangle())
            .onTapGesture { searchPresented = true }
            .background(OzenPalette.card, in: .rect(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.top, 22)
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    private var historyTools: some View {
        HStack(spacing: 0) {
            if search.showsAll, !sessions.isEmpty {
                Group {
                    ShareLink(
                        item: AllConversationsExport(
                            store: viewModel.historyStore,
                            marksUncertain: viewModel.display.markUncertainLines,
                            currentLanguageCode: viewModel.settings.languageCode,
                            onSkipped: { exportSkipped = $0 }
                        ),
                        preview: SharePreview(tr("כל השיחות מתוך אוזן", "All conversations from Ozen"))
                    ) {
                        Label(tr("שיתוף כל השיחות", "Share all conversations"), systemImage: "square.and.arrow.up")
                            .foregroundStyle(OzenPalette.teal)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                }
            }
            Group {
                Button(role: .destructive) {
                    confirmingDeleteAll = true
                } label: {
                    Label(tr("מחיקת הכול", "Delete all"), systemImage: "trash")
                        .foregroundStyle(OzenPalette.soft)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .disabled(!search.showsAll || (sessions.isEmpty && unreadable == 0 && !hasPendingAudioDeletion))
            }
        }
    }

    private var historyList: some View {
        List {
            Section { header }
            if viewModel.saveHistory, viewModel.historySaveFailure != nil {
                Label(tr("השמירה האחרונה של שיחה נכשלה, כנראה כי נגמר המקום בטלפון. ייתכן שמה שנאמר מאז לא נשמר.", "The last conversation save failed, probably because the phone is out of space. What was said since then may not have been saved."), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.readable(.red))
            }
            if search.isCurrent {
                speakerFilterSection
                if search.showsAll { expiryFailureSection }
                conversationsSection
                if search.showsAll {
                    onThisDaySection
                    historyActions.listRowBackground(OzenPalette.card)
                    savingSection.listRowBackground(OzenPalette.card)
                }
            } else {
                let waiting = tr("רק רגע", "Just a moment")
                if reduceMotion {
                    Text(waiting).foregroundStyle(.secondary)
                } else {
                    ProgressView(waiting)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(OzenPalette.page)
        .contentMargins(.horizontal, 18, for: .scrollContent)
        .contentMargins(.top, 0, for: .scrollContent)
        .listSectionSpacing(12)
        .scrollDismissesKeyboard(.interactively)
    }

    var body: some View {
        historyList
        .accessibilityIdentifier("historyScreen")
        .fileImporter(isPresented: $choosingRecording, allowedContentTypes: [.audio, .movie]) { picked in
            guard case .success(let url) = picked else { return }
            Task { await openRecording(url) }
        }
        .navigationDestination(isPresented: Binding(get: { transcribing != nil }, set: { if !$0 { transcribing = nil } })) {
            if let transcribing {
                TranscribeRecordingView(model: transcribing)
            }
        }
        .safeAreaInset(edge: .top) { exportNotice }
        .alert(recordingProblem ?? "", isPresented: Binding(get: { recordingProblem != nil }, set: { if !$0 { recordingProblem = nil } })) {
            Button(tr("סגירה", "Close"), role: .cancel) {}
        }
        .task(id: search.query) {
            // Every search reads every saved conversation from disk. Wait
            // for a pause in typing, then do it off the main thread, so a
            // year of history doesn't freeze the keyboard.
            if !search.query.isEmpty {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
            } else {
                illustratedSearch = false
            }
            await reloadInBackground()
        }
        .navigationTitle(tr("היסטוריה", "History"))
        .toolbar(.hidden, for: .navigationBar)
        .tint(OzenPalette.teal)
        .presentationCornerRadius(34)
        .confirmationDialog(
            Self.expiryWarning(count: pendingRetention.flatMap { expiredCount(under: $0) } ?? 0),
            isPresented: Binding(get: { pendingRetention != nil }, set: { if !$0 { pendingRetention = nil } }),
            titleVisibility: .visible
        ) {
            Button(tr("למחוק ולהמשיך כך", "Delete and continue this way"), role: .destructive) {
                if let retention = pendingRetention {
                    apply(retention)
                }
            }
            Button(tr("ביטול", "Cancel"), role: .cancel) {}
        } message: {
            Text(retentionMessage)
        }
        .alert(tr("המחיקה נכשלה", "Deletion failed"), isPresented: $deleteFailed) {
            Button(tr("סגירה", "Close"), role: .cancel) {}
        } message: {
            Text(tr("מה שלא נמחק עדיין שמור בטלפון. אפשר לנסות שוב.", "What wasn’t deleted is still saved on the phone. You can try again."))
        }
        .confirmationDialog(
            tr("למחוק את השיחה הזו?", "Delete this conversation?"),
            isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }),
            titleVisibility: .visible,
            presenting: pendingDeletion
        ) { session in
            Button(tr("מחיקה", "Delete"), role: .destructive) {
                delete(session)
            }
            Button(tr("ביטול", "Cancel"), role: .cancel) {}
        } message: { session in
            let name = session.title ?? CaptionLayout.directed(session.preview, languageCode: session.languageCode(orCurrent: viewModel.settings.languageCode))
            Text(name + "\n\n" + HistoryView.separateClipsNote())
        }
        .confirmationDialog(tr("למחוק את כל השיחות השמורות?", "Delete all saved conversations?"), isPresented: $confirmingDeleteAll, titleVisibility: .visible) {
            Button(tr("מחיקת הכול", "Delete all"), role: .destructive) {
                do {
                    try viewModel.deleteAllConversations()
                } catch {
                    viewModel.noteDeleteFailure(error)
                    deleteFailed = true
                }
                loadedQuery = nil
                reload()
            }
            Button(tr("ביטול", "Cancel"), role: .cancel) {}
        } message: {
            Text(HistoryView.deleteAllMessage(unreadable: unreadable))
        }
    }

    /// Picking a shorter time asks first when it would delete something
    /// right away; anything else just takes effect.
    private var retentionChoice: Binding<HistoryRetention> {
        Binding(
            get: { viewModel.historyRetention },
            set: { choice in
                guard let count = expiredCount(under: choice) else { return }
                if count != 0 {
                    pendingRetention = choice
                } else {
                    apply(choice)
                }
            }
        )
    }

    private var retentionMessage: String {
        let kept = tr("שיחות עם שורה מסומנת או עם שם לא יימחקו.", "Conversations with a starred line or a name won’t be deleted.")
        guard let cutoff = pendingRetention?.cutoff(now: Date().timeIntervalSince1970),
              let damagedDates, damagedDates.contains(where: { $0 < cutoff }) else { return kept }
        return tr("המספר כולל גם קובצי שיחות פגומים שלא מופיעים בהיסטוריה.", "This includes damaged conversation files that don’t appear in History.") + " " + kept
    }

    private func expiredCount(under retention: HistoryRetention) -> Int? {
        guard let damagedDates else { return nil }
        return retention.expiringCount(in: sessions, damagedDates: damagedDates, now: Date().timeIntervalSince1970)
    }

    private func apply(_ retention: HistoryRetention) {
        viewModel.historyRetention = retention
        Task {
            await viewModel.deleteExpiredHistory()
            await reloadInBackground()
        }
    }

    static func expiryWarning(count: Int) -> String {
        switch count {
        case 1: return tr("שיחה ישנה אחת תימחק עכשיו", "1 old conversation will be deleted now")
        case 2: return tr("שתי שיחות ישנות יימחקו עכשיו", "2 old conversations will be deleted now")
        default: return ConversationStats.oldConversationsDeletedText(count)
        }
    }

    static func name(for retention: HistoryRetention) -> String {
        switch retention {
        case .forever: return tr("אף פעם", "Never")
        case .year: return tr("אחרי שנה", "After a year")
        case .threeMonths: return tr("אחרי 3 חודשים", "After 3 months")
        case .month: return tr("אחרי חודש", "After a month")
        case .week: return tr("אחרי שבוע", "After a week")
        }
    }

    private func reload() {
        Task { await reloadInBackground() }
    }

    private func reloadInBackground() async {
        loadGeneration += 1
        let generation = loadGeneration
        let store = viewModel.historyStore
        let text = search.query
        let protected = viewModel.protectedHistoryIDs
        let problemAudio = viewModel.problemAudio
        let (listing, size, pendingAudio) = await Task.detached(priority: .userInitiated) {
            let listing = store.historyForDisplay(query: text, protecting: protected)
            let pending = text.isEmpty && listing.summaries.isEmpty && problemAudio?.hasPendingDeletion() == true
            return (listing, text.isEmpty ? store.totalSizeOnDisk() : 0, pending)
        }.value
        // A newer search may have finished first; only the current one wins.
        guard !Task.isCancelled, generation == loadGeneration, text == search.query else { return }
        loadedQuery = text
        sessions = listing.summaries
        hasPendingAudioDeletion = pendingAudio
        damagedDates = listing.damagedDates
        unreadable = listing.unreadable
        totalSize = size
        speakerFilter = TranscriptSessionSummary.speakerFilter(speakerFilter, keptAfterLoading: listing.summaries, everyConversation: text.isEmpty)
    }
}

private struct HistorySearchIllustration: View {
    @Binding var settled: Bool
    let hasSpeaker: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var direction
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var height

    private var lens: some View {
        ZStack {
            Capsule()
                .fill(OzenPalette.teal)
                .frame(width: 9, height: 25)
                .rotationEffect(.degrees(-45))
                .offset(x: 21, y: 21)
            Circle()
                .fill(Color(rgb: CaptionColors.yellow))
                .overlay { Circle().strokeBorder(OzenPalette.teal, lineWidth: 5) }
            Circle()
                .trim(from: 0.54, to: 0.70)
                .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .padding(11)
        }
        .frame(width: 44, height: 44)
    }

    var body: some View {
        let atRest = settled || reduceMotion
        let scale: CGFloat = height == .compact || typeSize >= .xxLarge || hasSpeaker ? 0.65 : 1
        ZStack(alignment: .topLeading) {
            Capsule()
                .fill(OzenPalette.teal.opacity(0.66))
                .frame(width: 76, height: 11)
                .offset(x: 6, y: 10)
            Capsule()
                .fill(OzenPalette.teal.opacity(0.34))
                .frame(width: 56, height: 11)
                .offset(x: 6, y: 30)
            lens
                .offset(x: atRest ? 52 : 24, y: atRest ? 17 : 9)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: atRest)
        }
        .frame(width: 112, height: 76, alignment: .topLeading)
        .environment(\.layoutDirection, .leftToRight)
        .scaleEffect(x: direction == .rightToLeft ? -scale : scale, y: scale)
        .frame(width: 112 * scale, height: 76 * scale)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
        .onAppear { if !settled { settled = true } }
    }
}

private struct SessionRow: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let session: TranscriptSessionSummary
    let languageCode: String
    let showsDate: Bool
    let isSearchResult: Bool

    private var preview: some View {
        let isTitle = session.title == session.preview
        let rtl = CaptionLayout.readsRightToLeft(session.preview, languageCode: languageCode)
        let words = CaptionSpeechText.preview(session.preview, languageCode: languageCode)
        return Text(words)
            .accessibilityLabel(Text(words))
            .font(isTitle ? .headline : .body)
            .lineLimit(dynamicTypeSize.isAccessibilitySize || isSearchResult || isTitle ? nil : 1)
            .foregroundStyle(isSearchResult ? OzenPalette.ink : OzenPalette.soft)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, isSearchResult ? 8 : 0)
            .padding(.vertical, isSearchResult ? 5 : 0)
            .background {
                if isSearchResult {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color(rgb: CaptionColors.highlightField(onDark: colorScheme == .dark)))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
    }

    @ScaledMetric private var nameSize: CGFloat = 18

    private var names: String {
        session.speakerNames.prefix(3).joined(separator: ", ") + (session.speakerNames.count > 3 ? tr(" ועוד", " and more") : "")
    }

    private var timestamp: some View {
        let started = Date(timeIntervalSince1970: session.startedAt)
        return Text(started.formatted(inAppLanguage: showsDate ? .abbreviated : .omitted, time: .shortened, utcOffsetSeconds: session.utcOffsetSeconds))
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(OzenPalette.soft)
    }

    private var name: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(session.title ?? (names.isEmpty ? tr("שיחה", "Conversation") : names))
                .font(.system(size: nameSize, weight: .semibold))
                .foregroundStyle(OzenPalette.ink)
                .fixedSize(horizontal: false, vertical: true)
            if session.starredCount > 0 {
                Image(systemName: "star.fill")
                    .font(.footnote)
                    .foregroundStyle(.readable(.yellow))
                    .accessibilityLabel(ConversationStats.linesText(session.starredCount, adjective: (singular: "מסומנת", plural: "מסומנות"), englishAdjective: "starred"))
            }
        }
    }

    private var counts: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            if session.starredCount > 1 {
                Text(ConversationStats.linesText(session.starredCount, adjective: (singular: "מסומנת", plural: "מסומנות"), englishAdjective: "starred"))
                    .accessibilityHidden(true)
            }
            Text(ConversationStats.linesText(session.segmentCount))
            if let duration = session.durationSeconds {
                Text(ConversationStats.minutesText(duration))
            }
        }
        .font(.footnote.monospacedDigit())
        .foregroundStyle(OzenPalette.soft)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    name.fixedSize()
                    Spacer(minLength: 8)
                    timestamp.fixedSize()
                }
                VStack(alignment: .leading, spacing: 5) {
                    name
                    timestamp
                }
            }
            if !session.preview.isEmpty && session.preview != session.title { preview }
            if session.title != nil && !names.isEmpty {
                Text(names).font(.subheadline).foregroundStyle(OzenPalette.soft)
            }
            counts
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}
