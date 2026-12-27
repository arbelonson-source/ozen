import SwiftUI
import UniformTypeIdentifiers
import OzenKit

/// Past conversations: searchable list, full read-back, share as text,
/// delete. Everything stays on the phone.
struct HistoryView: View {
    @Bindable var viewModel: LiveCaptionViewModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var query = ""
    @State private var loadedQuery: String?
    @State private var sessions: [TranscriptSessionSummary] = []
    @State private var damagedDates: [TimeInterval]?
    @State private var totalSize: Int64 = 0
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

    private var transcribeSection: some View {
        Section {
            Button {
                choosingRecording = true
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tr("המרת הקלטה לטקסט", "Transcribe a recording"))
                        Text(tr("הודעה קולית, הרצאה או סרטון. ההקלטה נשארת בטלפון.", "A voice note, lecture or video. The recording stays on this phone."))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    if openingRecording {
                        ProgressView()
                    } else {
                        Image(systemName: "waveform")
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

    private var savingSection: some View {
        HistorySection(
            title: tr("שמירת שיחות", "Saving conversations"),
            disclosureID: "historySavingDisclosure",
            showsHeading: false,
            canFold: !sessions.isEmpty && viewModel.saveHistory && viewModel.historySaveFailure == nil
        ) {
            Toggle(tr("שמירת שיחות", "Save conversations"), isOn: $viewModel.saveHistory)
            retentionRow.disabled(damagedDates == nil)
        } footer: {
            Text(Self.savingFooter(saving: viewModel.saveHistory, size: ModelManagerView.format(bytes: totalSize), retention: viewModel.historyRetention))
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

    /// Said before Delete all: it takes the conversations the footer promises
    /// to keep, and can't be undone.
    static func deleteAllMessage() -> String {
        tr("כל השיחות השמורות יימחקו, גם אלה עם שורה מסומנת או עם שם, וגם השיחה הנוכחית. אי אפשר לבטל את זה.", "Every saved conversation is deleted, including those with a starred line or a name, and the current one. This can’t be undone.")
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
                        sessionLink(session)
                    }
                } header: {
                    Text(tr("בתאריך הזה בשנים קודמות", "On this date in earlier years"))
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

    private var starredSection: some View {
        Section {
            NavigationLink {
                StarredLinesView(viewModel: viewModel, onHistoryChanged: reload)
            } label: {
                starredRowLayout {
                    Label(tr("שורות מסומנות", "Starred lines"), systemImage: "star.fill")
                    if !dynamicTypeSize.isAccessibilitySize { Spacer() }
                    Text("\(sessions.reduce(0) { $0 + $1.starredCount })")
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("starredLinesRow")
        }
    }

    /// Under "today", "yesterday", a weekday or a date: "what the doctor
    /// said on Tuesday" is found by the day, not by reading every date.
    @ViewBuilder
    private var conversationsSection: some View {
        if filteredSessions.isEmpty {
            Section {
                Text(emptyConversationsMessage)
                    .foregroundStyle(.secondary)
            } header: {
                Text(tr("שיחות", "Conversations"))
            }
        }
        ForEach(sessionDays) { day in
            Section {
                ForEach(day.sessions) { session in
                    sessionLink(session)
                }
            } header: {
                Text(day.title)
            }
        }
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
                        .padding(.horizontal, 16)
                        .padding(.vertical, 2)
                    }
                    .onChange(of: speakerFilter) { _, name in
                        if let name { scroller.scrollTo(name) }
                    }
                }
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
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
            .background(isSelected ? Color.blue.deepShade : Color(.secondarySystemBackground), in: Capsule())
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var sessionDays: [HistoryDay] {
        HistoryDays.grouped(filteredSessions, now: Date().timeIntervalSince1970, utcOffsetSeconds: HistoryDays.localOffset)
    }

    private func sessionLink(_ session: TranscriptSessionSummary) -> some View {
        NavigationLink {
            HistoryDetailView(viewModel: viewModel, sessionID: session.id, searchQuery: search.query, onHistoryChanged: reload)
        } label: {
            SessionRow(session: session, languageCode: session.languageCode(orCurrent: viewModel.settings.languageCode), isSearchResult: !search.query.isEmpty)
        }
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
            .background(.regularMaterial)
        }
    }

    private var historyList: some View {
        List {
            if viewModel.saveHistory, viewModel.historySaveFailure != nil {
                Label(tr("השמירה האחרונה של שיחה נכשלה, כנראה כי נגמר המקום בטלפון. ייתכן שמה שנאמר מאז לא נשמר.", "The last conversation save failed, probably because the phone is out of space. What was said since then may not have been saved."), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.readable(.red))
            }
            if search.isCurrent {
                speakerFilterSection
                if search.showsAll {
                    if sessions.contains(where: { $0.starredCount > 0 }) {
                        starredSection
                    }
                    transcribeSection
                    savingSection
                    onThisDaySection
                }
                conversationsSection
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
        .searchable(text: $query, prompt: tr("חיפוש במה שנאמר", "Search what was said"))
        .task(id: search.query) {
            // Every search reads every saved conversation from disk. Wait
            // for a pause in typing, then do it off the main thread, so a
            // year of history doesn't freeze the keyboard.
            if !search.query.isEmpty {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
            }
            await reloadInBackground()
        }
        .navigationTitle(tr("היסטוריה", "History"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if search.showsAll, !sessions.isEmpty {
                ToolbarItem(placement: .primaryAction) {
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
                    }
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button(role: .destructive) {
                    confirmingDeleteAll = true
                } label: {
                    Label(tr("מחיקת הכול", "Delete all"), systemImage: "trash")
                }
                .disabled(!search.showsAll || sessions.isEmpty)
            }
        }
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
            Text(session.title ?? CaptionLayout.directed(session.preview, languageCode: session.languageCode(orCurrent: viewModel.settings.languageCode)))
        }
        .confirmationDialog(tr("למחוק את כל השיחות השמורות?", "Delete all saved conversations?"), isPresented: $confirmingDeleteAll, titleVisibility: .visible) {
            Button(tr("מחיקת הכול", "Delete all"), role: .destructive) {
                do {
                    try viewModel.deleteAllConversations()
                } catch {
                    viewModel.noteDeleteFailure(error)
                    deleteFailed = true
                }
                reload()
            }
            Button(tr("ביטול", "Cancel"), role: .cancel) {}
        } message: {
            Text(HistoryView.deleteAllMessage())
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
        let store = viewModel.historyStore
        let text = search.query
        let protected = viewModel.protectedHistoryIDs
        let (listing, size) = await Task.detached(priority: .userInitiated) {
            (store.historyForDisplay(query: text, protecting: protected), text.isEmpty ? store.totalSizeOnDisk() : 0)
        }.value
        // A newer search may have finished first; only the current one wins.
        guard !Task.isCancelled, text == search.query else { return }
        loadedQuery = text
        sessions = listing.summaries
        damagedDates = listing.damagedDates
        unreadable = listing.unreadable
        totalSize = size
        speakerFilter = TranscriptSessionSummary.speakerFilter(speakerFilter, keptAfterLoading: listing.summaries, everyConversation: text.isEmpty)
    }
}

private struct SessionRow: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let session: TranscriptSessionSummary
    let languageCode: String
    /// True while a search query is active, so the preview below (which
    /// `TranscriptHistoryStore.search` fills with the matching line, not
    /// always the conversation's first line) reads as a match rather than
    /// a plain opening line.
    var isSearchResult: Bool = false

    // Long durations and star counts must leave room for the time and line count.
    private var metadataLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title = session.title {
                Text(title)
                    .font(.headline)
            }
            metadataLayout {
                Text(Date(timeIntervalSince1970: session.startedAt).formatted(inAppLanguage: .omitted, time: .shortened, utcOffsetSeconds: session.utcOffsetSeconds))
                    .font(session.title == nil ? .headline : .subheadline)
                    .monospacedDigit()
                    .layoutPriority(1)
                if let duration = session.durationSeconds {
                    Text(ConversationStats.minutesText(duration))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            if !session.speakerNames.isEmpty {
                Label(session.speakerNames.prefix(3).joined(separator: ", ") + (session.speakerNames.count > 3 ? tr(" ועוד", " and more") : ""), systemImage: "person.2")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if isSearchResult {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(Color.blue.readable(on: colorScheme))
                        .accessibilityHidden(true)
                }
                Text(CaptionSpeechText.preview(session.preview, languageCode: languageCode))
                    .font(.body)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize || isSearchResult ? nil : 2)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.layoutDirection, CaptionLayout.readsRightToLeft(session.preview, languageCode: languageCode) ? .rightToLeft : .leftToRight)
            metadataLayout {
                Text(ConversationStats.linesText(session.segmentCount))
                if session.starredCount > 0 {
                    Label("\(session.starredCount)", systemImage: "star.fill")
                        .foregroundStyle(Color.yellow.readable(on: colorScheme))
                        .accessibilityLabel(ConversationStats.linesText(session.starredCount, adjective: (singular: "מסומנת", plural: "מסומנות"), englishAdjective: "starred"))
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}
