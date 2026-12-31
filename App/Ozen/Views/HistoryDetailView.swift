import SwiftUI
import UIKit
import OzenKit

/// Not observed, so a VoiceOver swipe does not redraw the whole list.
private final class FocusMoveCounter {
    var count = 0
}

struct HistoryDetailView: View {
    let viewModel: LiveCaptionViewModel
    let sessionID: UUID
    /// The search that led here, if any: its lines are highlighted and
    /// the first one is scrolled into view.
    var searchQuery: String = ""
    /// A line to open at, when arriving from the starred lines list.
    var initialLineID: UUID?
    /// Something in saved history changed here (a deletion, a new name).
    let onHistoryChanged: () -> Void
    @State private var record: TranscriptSessionRecord?
    @State private var stats: ConversationStats?
    @State private var lineIndex = HistoryDetailIndex()
    private var matches: [UUID] { lineIndex.matches }
    @State private var timeMarks: Set<UUID> = []
    @State private var selectedMatch: Int?
    private var currentMatch: Int { selectedMatch ?? 0 }
    @State private var previousSteps = 0
    @State private var nextSteps = 0
    private var scrollRequest: Int { previousSteps + nextSteps }
    @State private var hasLoaded = false
    /// The rest of what the screen shows, worked out after the lines are
    /// on screen; a newer reading or the screen closing stops it.
    @State private var extrasTask: Task<Void, Never>?
    @State private var visibleLines = VisibleLines()
    @State private var placeRequest: PlaceRequest?
    /// The first read found the file there but unreadable just now; it is
    /// read again every few seconds until it reads, and Try again (a new
    /// value here) reads it at once.
    @State private var cantRead = false
    @State private var readTries = 0
    /// This conversation's readings once it is shown, numbered as each
    /// reads the file (see `refresh()`).
    @State private var rereads = HistoryRereads()
    /// The reading after a star, a fix or a name, read again every few
    /// seconds while it can't be read just now.
    @State private var rereading: Task<Void, Never>?
    /// The line this was opened at, lit up for a moment once scrolled to.
    @State private var arrivedLineID: UUID?
    @State private var arrivalTask: Task<Void, Never>?
    /// VoiceOver is moved onto a line jumped to; the flash alone left it
    /// reading from where the jump was made.
    @AccessibilityFocusState private var focusedLineID: UUID?
    /// VoiceOver sitting on "Opening the conversation" when the spinner
    /// is replaced by the lines would otherwise be left on nothing.
    @AccessibilityFocusState private var waitHasFocus: Bool
    @State private var focusTask: Task<Void, Never>?
    /// Times VoiceOver focus left the wait while it was still shown: the
    /// person moved onto a control, so the lines do not pull it back. Not
    /// counted once the lines replace the wait, because VoiceOver moves
    /// focus by itself then.
    @State private var focusMoves = FocusMoveCounter()
    /// The share text, built once per loaded record and export setting.
    @State private var exportedText: String?
    @State private var subtitlesURL: URL?
    @State private var confirmingDelete = false
    @State private var deleteFailed = false
    @State private var starRefused = false
    @State private var nameRefused = false
    @State private var renaming = false
    @State private var fixingLine: SavedSegment?
    @State private var newTitle = ""
    @Environment(\.dismiss) private var dismiss
    /// The jumps to a line land without a long animated scroll, as on the
    /// caption screen.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private final class VisibleLines {
        var rows: [UUID: HistoryPlace] = [:]
        var viewportHeight = 0.0
        var firstRestTop: Double?
    }

    private struct PlaceRequest: Equatable {
        let place: HistoryPlace
        let viewportHeight: Double
        let serial: Int
    }

    private struct ExportKey: Equatable, Sendable {
        let record: TranscriptSessionRecord
        let marksUncertain: Bool
        let languageCode: String
        let timeZone: String
    }

    private var exportKey: ExportKey? {
        record.map {
            ExportKey(record: $0, marksUncertain: viewModel.display.markUncertainLines, languageCode: viewModel.settings.languageCode, timeZone: TimeZone.current.identifier)
        }
    }

    private var isSearch: Bool {
        !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    nonisolated private static let listSpace = "historyList"

    /// "What time was the appointment again?": every line with a number in
    /// it, gathered at the top, each one a tap away from where it was said.
    private func numbersSection(_ record: TranscriptSessionRecord, proxy: ScrollViewProxy) -> some View {
        HistorySection(title: tr("מספרים שנאמרו", "Numbers mentioned"), disclosureID: "historyNumbersDisclosure", disclosureOverride: true) {
            // Numbered rather than by line: the transcript below already
            // uses the line IDs, and a second view with the same ID would
            // be the one a tap scrolls to.
            ForEach(Array(lineIndex.numberLines.enumerated()), id: \.offset) { _, segment in
                let line = NumberLineLabel(
                    segment: segment,
                    isUncertain: viewModel.display.markUncertainLines
                        && CaptionConfidence.isUncertain(segment, engine: record.engine, model: record.modelVariant),
                    languageCode: record.languageCode(of: segment, orCurrent: viewModel.settings.languageCode),
                    slots: lineIndex.slots
                )
                Button {
                    if !isSearch {
                        selectedMatch = Self.starPosition(afterJumpTo: segment.id, in: matches, from: selectedMatch)
                    }
                    jump(to: segment.id, proxy: proxy)
                } label: {
                    line
                }
                .accessibilityLabel(Text(line.accessibilityText))
                .accessibilityHint(tr("מעבר לשורה בשיחה", "Jump to this line in the conversation"))
                .contextMenu { copyButton(segment.text) }
                .accessibilityActions { copyButton(segment.text) }
            }
            if lineIndex.moreNumberLines > 0 {
                Text(tr("ועוד %1 עם מספרים בהמשך השיחה", "Plus %1 with numbers later in the conversation", args: ["\(ConversationStats.linesText(lineIndex.moreNumberLines))"]))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } footer: {
            Text(tr("שעות, כמויות ומספרי טלפון מהשיחה. הקישו על שורה כדי לעבור אליה.", "Times, amounts, and phone numbers from the conversation. Tap a line to jump to it."))
        }
    }

    static func showsSpeaker(for segment: SavedSegment, in index: HistoryDetailIndex) -> Bool {
        let previous = index.previous(before: segment.id)
        // A jump can land far from the start of the turn. Repeat the name
        // only on the first of several adjacent stars or search results.
        if let previous, (index.isMatch(segment.id) && !index.isMatch(previous.id)) ||
            (segment.isStarred && !previous.isStarred && !index.isMatch(segment.id)) {
            return CaptionLayout.showsSpeakerLabel(for: segment, after: nil)
        }
        return CaptionLayout.showsSpeakerLabel(for: segment, after: previous)
    }

    private func transcriptList(_ record: TranscriptSessionRecord) -> some View {
        let currentID = selectedMatch.flatMap { matches.indices.contains($0) ? matches[$0] : nil }
        let selectedID = arrivedLineID ?? currentID
        return ScrollViewReader { proxy in
            List {
                Text(record.title ?? tr("שיחה", "Conversation"))
                    .font(.largeTitle.bold())
                    .foregroundStyle(OzenPalette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 4, trailing: 4))
                    .listRowBackground(Color.clear)
                if record.cutShort {
                    Section {
                        Label(TranscriptSessionRecord.cutShortNote, systemImage: "exclamationmark.triangle")
                            .accessibilityElement(children: .combine)
                    }
                }
                if let stats, stats.totalWords > 0 {
                    ConversationSummarySection(stats: stats, slots: lineIndex.slots)
                        .listRowBackground(OzenPalette.card)
                }
                if !lineIndex.numberLines.isEmpty {
                    numbersSection(record, proxy: proxy)
                        .listRowBackground(OzenPalette.card)
                }
                Section {
                    ForEach(record.segments) { segment in
                        let isMatch = lineIndex.isMatch(segment.id)
                        let isSelected = segment.id == selectedID
                        SavedLineRow(
                            segment: segment,
                            showsSpeaker: Self.showsSpeaker(for: segment, in: lineIndex),
                            slots: lineIndex.slots,
                            showsTime: isMatch || segment.isStarred || timeMarks.contains(segment.id),
                            recordingStart: record.fromRecording ? record.startedAt : nil,
                            utcOffsetSeconds: record.utcOffsetSeconds(at: segment.startTimestamp),
                            markUncertain: viewModel.display.markUncertainLines,
                            engine: record.engine,
                            model: record.modelVariant,
                            fontSize: viewModel.display.fontSize,
                            emphasizeNumbers: viewModel.display.emphasizeNumbers,
                            isMatch: isMatch,
                            languageCode: record.languageCode(of: segment, orCurrent: viewModel.settings.languageCode)
                        )
                        // The caption screen's highlight yellow, drawn solid so the
                        // speaker colours keep their contrast on it whatever the
                        // list draws behind (colour-contrast.json, found.* rows).
                        .listRowBackground(
                            ZStack {
                                OzenPalette.card
                                if isMatch || isSelected {
                                    SavedLineHighlight(isSelected: isSelected, showsField: isMatch || segment.id == arrivedLineID)
                                }
                            }
                        )
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 10, leading: 18, bottom: 10, trailing: 18))
                        .accessibilityAddTraits(isSelected && segment.id == currentID ? .isSelected : [])
                        .accessibilityFocused($focusedLineID, equals: segment.id)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.listSpace)) } action: { frame in
                            visibleLines.rows[segment.id] = HistoryPlace(id: segment.id, top: frame.minY, height: frame.height)
                            if segment.id == record.segments.first?.id, visibleLines.firstRestTop == nil { visibleLines.firstRestTop = Double(frame.minY) }
                        }
                        .onDisappear { visibleLines.rows[segment.id] = nil }
                        .contextMenu {
                            starButton(segment)
                            if segment.isCommitted { fixButton(segment) }
                            copyButton(segment.text)
                        }
                        .accessibilityActions {
                            starButton(segment)
                            if segment.isCommitted { fixButton(segment) }
                            copyButton(segment.text)
                        }
                    }
                } header: {
                    Text(HistoryDays.heading(startedAt: record.startedAt, utcOffsetSeconds: record.utcOffsetSeconds))
                        .font(.title3.bold())
                        .textCase(nil)
                        .foregroundStyle(OzenPalette.ink)
                        .accessibilityAddTraits(.isHeader)
                } footer: {
                    Text(record.sourceLine)
                }
            }
            .scrollContentBackground(.hidden)
            .background(OzenPalette.page)
            .listSectionSpacing(12)
            .contentMargins(.horizontal, 18, for: .scrollContent)
            .contentMargins(.top, 10, for: .scrollContent)
            .task {
                // Give the list a moment to lay out, then open where the
                // search found something instead of at the top.
                guard let target = isSearch ? matches.first : initialLineID else { return }
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled, scrollRequest == 0, arrivedLineID == nil else { return }
                jump(to: target, proxy: proxy)
            }
            .onChange(of: placeRequest) { _, request in
                guard let request else { return }
                Task { @MainActor in
                    await Task.yield()
                    guard placeRequest == request else { return }
                    proxy.scrollTo(request.place.id, anchor: UnitPoint(x: 0.5, y: request.place.anchorY(viewportHeight: request.viewportHeight)))
                }
            }
            .coordinateSpace(name: Self.listSpace)
            .onGeometryChange(for: Double.self) { $0.size.height } action: { visibleLines.viewportHeight = $0 }
            .onChange(of: scrollRequest) { _, _ in
                guard let currentID else { return }
                jump(to: currentID, proxy: proxy)
            }
        }
    }

    private func jump(to id: UUID, proxy: ScrollViewProxy) {
        placeRequest = nil
        withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(id, anchor: .center) }
        focusLine(id)
        guard !isSearch else { return }
        arrivalTask?.cancel()
        arrivedLineID = id
        arrivalTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) { arrivedLineID = nil }
        }
    }

    private func fixButton(_ segment: SavedSegment) -> some View {
        Button {
            fixingLine = segment
        } label: {
            Label(tr("תיקון מילה", "Fix a word"), systemImage: "character.cursor.ibeam")
        }
    }

    /// Marks a line as important after the conversation, which also keeps
    /// the conversation from being cleared out automatically.
    private func starButton(_ segment: SavedSegment) -> some View {
        Button {
            if !viewModel.toggleStarInHistory(sessionID: sessionID, segmentID: segment.id) { starRefused = true }
            onHistoryChanged()
            refreshAfterChange()
        } label: {
            if segment.isStarred {
                Label(tr("הסרת הסימון", "Remove the star"), systemImage: "star.slash")
            } else {
                Label(tr("סימון כחשובה", "Mark as important"), systemImage: "star")
            }
        }
    }

    /// Waits for the scroll to bring the line on screen: a row the list
    /// hasn't drawn yet can't take VoiceOver.
    /// With `keepingMovedFocus`, a person who moved VoiceOver focus during
    /// the wait is not pulled back to this line.
    private func focusLine(_ id: UUID, keepingMovedFocus: Bool = false) {
        focusTask?.cancel()
        let focusWhenScheduled = focusedLineID
        focusTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            if keepingMovedFocus, !HistoryOpening.arrivalFocusStillApplies(
                focusWhenScheduled: focusWhenScheduled,
                focusNow: focusedLineID,
                personMovesWhileLoading: focusMoves.count
            ) { return }
            focusedLineID = id
            #if DEBUG
            VoiceOverWalkFixtures.logFocus(record?.segments.first { $0.id == id }?.text ?? "")
            #endif
        }
    }

    /// A phone number or an address said, to paste somewhere else.
    private func copyButton(_ text: String) -> some View {
        Button {
            PrivateClipboard.copy(CaptionLayout.copiedText(text))
        } label: {
            Label(tr("העתקה", "Copy"), systemImage: "doc.on.doc")
        }
    }

    private var nextMatchTitle: String {
        if isSearch {
            return tr("התוצאה הבאה (%1 מתוך %2)", "Next match (%1 of %2)", args: ["\(currentMatch + 1)", "\(matches.count)"])
        }
        return selectedMatch != nil && matches.count > 1
            ? tr("השורה המסומנת הבאה (%1 מתוך %2)", "Next starred (%1 of %2)", args: ["\(currentMatch + 1)", "\(matches.count)"])
            : tr("לשורות המסומנות (%1)", "To starred lines (%1)", args: ["\(matches.count)"])
    }

    /// A numbered line can also be a star. An ordinary number only flashes
    /// the destination, leaving the next star where the reader left it.
    static func starPosition(afterJumpTo id: UUID, in stars: [UUID], from current: Int?) -> Int? {
        stars.firstIndex(of: id) ?? current
    }

    private func step(backwards: Bool) {
        guard let next = lineIndex.destination(from: selectedMatch, backwards: backwards) else { return }
        selectedMatch = next
        if backwards { previousSteps += 1 } else { nextSteps += 1 }
    }

    @ViewBuilder
    private func stepSymbol(_ name: String, taps: Int) -> some View {
        if reduceMotion {
            Image(systemName: name)
        } else {
            Image(systemName: name)
                .symbolEffect(.bounce, value: taps)
        }
    }

    private func nextMatchLabel(_ text: String) -> some View {
        HStack(spacing: 8) {
            if matches.count == 1 {
                stepSymbol("star.fill", taps: nextSteps)
            } else if !isSearch {
                Image(systemName: "star.fill")
            }
            Text(text)
                .contentTransition(reduceMotion ? .identity : .numericText(value: Double(currentMatch + 1)))
                .animation(reduceMotion ? nil : .spring(duration: 0.28, bounce: 0.10), value: scrollRequest)
            if matches.count > 1 { stepSymbol("chevron.down", taps: nextSteps) }
        }
    }

    private var nextMatchButton: some View {
        let title = nextMatchTitle
        let count = (isSearch || selectedMatch != nil) && matches.count > 1
            ? tr("%1 מתוך %2", "%1 of %2", args: ["\(currentMatch + 1)", "\(matches.count)"])
            : "\(matches.count)"
        return Button {
            step(backwards: false)
        } label: {
            ViewThatFits(in: .horizontal) {
                nextMatchLabel(title)
                nextMatchLabel(count)
                stepSymbol(matches.count > 1 ? "chevron.down" : "star.fill", taps: nextSteps)
            }
            .monospacedDigit()
            .lineLimit(1)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
    }

    @ViewBuilder
    private var matchControls: some View {
        if matches.count > (isSearch ? 1 : 0) {
            HStack(spacing: 12) {
                if matches.count > 1 {
                    Button {
                        step(backwards: true)
                    } label: {
                        stepSymbol("chevron.up", taps: previousSteps)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(isSearch ? tr("התוצאה הקודמת", "Previous match") : tr("השורה המסומנת הקודמת", "Previous starred line"))
                }
                nextMatchButton
            }
            .font(.headline)
            .buttonStyle(.plain)
            .foregroundStyle(OzenPalette.teal)
            .padding(.vertical, 4)
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity)
            .background(OzenPalette.page)
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if let record {
            ToolbarItem(placement: .primaryAction) {
                // One control for both states, so VoiceOver focus stays put when the text is ready.
                ShareLink(
                    item: exportedText ?? "",
                    subject: Text(tr("שיחה מתוך אוזן", "Conversation from Ozen")),
                    message: Text(Date(timeIntervalSince1970: record.startedAt).formatted(inAppLanguage: .abbreviated, time: .shortened, utcOffsetSeconds: record.utcOffsetSeconds))
                ) {
                    Label(tr("שיתוף", "Share"), systemImage: "square.and.arrow.up")
                }
                .disabled(exportedText == nil)
            }
            ToolbarItem(placement: .secondaryAction) {
                if let subtitlesURL {
                    ShareLink(item: subtitlesURL) {
                        Label(tr("שיתוף ככתוביות (SRT)", "Share as subtitles (.srt)"), systemImage: "captions.bubble")
                    }
                }
            }
            ToolbarItem(placement: .secondaryAction) {
                Button {
                    newTitle = record.title ?? ""
                    renaming = true
                } label: {
                    Label(tr("מתן שם לשיחה", "Name this conversation"), systemImage: "pencil")
                }
            }
            ToolbarItem(placement: .secondaryAction) {
                Button(role: .destructive) {
                    confirmingDelete = true
                } label: {
                    Label(tr("מחיקה", "Delete"), systemImage: "trash")
                }
            }
        }
    }

    @ViewBuilder private var openingConversation: some View {
        let opening = tr("פותחים את השיחה", "Opening the conversation")
        if reduceMotion {
            Text(opening)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding()
        } else {
            ProgressView()
                .accessibilityLabel(opening)
        }
    }

    var body: some View {
        Group {
            if cantRead {
                ContentUnavailableView {
                    Label(tr("אי אפשר לקרוא את השיחה כרגע", "The conversation can’t be read just now"), systemImage: "clock.arrow.circlepath")
                } description: {
                    Text(tr("השיחה עדיין שמורה בטלפון. מנסים שוב בעוד כמה שניות.", "It’s still saved on the phone. Trying again in a few seconds."))
                } actions: {
                    Button(tr("נסו שוב", "Try again")) { readTries += 1 }
                }
            } else if !hasLoaded {
                openingConversation
                    .accessibilityFocused($waitHasFocus)
            } else if let record {
                transcriptList(record)
            } else {
                ContentUnavailableView(tr("השיחה לא נמצאה", "Conversation not found"), systemImage: "questionmark.folder")
            }
        }
        .navigationTitle("")
        .tint(OzenPalette.teal)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { viewModel.historyOpened(sessionID) }
        .onDisappear {
            viewModel.historyClosed(sessionID)
            rereading?.cancel()
            extrasTask?.cancel()
            focusTask?.cancel()
            arrivalTask?.cancel()
            arrivedLineID = nil
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { matchControls }
        .toolbar { toolbarContent }
        .onChange(of: waitHasFocus) { wasOnTheWait, isOnTheWait in
            focusMoves.count = HistoryOpening.personMovesWhileLoading(after: focusMoves.count, stillLoading: !hasLoaded, wasOnTheWait: wasOnTheWait, isOnTheWait: isOnTheWait)
        }
        .task(id: exportKey) {
            exportedText = nil
            subtitlesURL = nil
            guard let key = exportKey else { return }
            let text = await Task.detached(priority: .userInitiated) {
                TranscriptHistoryStore.exportText(
                    key.record,
                    utcOffsetAt: { TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: $0)) },
                    marksUncertain: key.marksUncertain,
                    currentLanguageCode: key.languageCode
                )
            }.value
            guard !Task.isCancelled else { return }
            exportedText = text
            let name = key.record.title ?? tr("שיחה מתוך אוזן", "Conversation from Ozen")
            let id = sessionID
            let generation = ExportScratchFolder.standard.beginShare(key: id)
            let url = await Task.detached(priority: .userInitiated) {
                ExportScratchFolder.standard.writeShare(HistorySubtitles.srt(key.record, languageCode: key.languageCode), name: name, fileExtension: "srt", key: id, generation: generation)
            }.value
            guard !Task.isCancelled else { return }
            subtitlesURL = url
            #if DEBUG
            VoiceOverWalkFixtures.logTime(url == nil ? "subtitles failed" : "subtitles ready")
            #endif
        }
        .sheet(item: $fixingLine) { line in
            FixWordSheet(text: line.text, languageCode: record?.languageCode(of: line, orCurrent: viewModel.settings.languageCode) ?? viewModel.settings.languageCode, fixes: viewModel.wordFixes) { fix, always in
                let result = viewModel.applyWordFix(fix, always: always, lineID: line.id, sessionID: sessionID)
                onHistoryChanged()
                refreshAfterChange()
                return result
            }
            .alertOverlay(for: viewModel)
        }
        .alert(tr("שם השיחה", "Conversation name"), isPresented: $renaming) {
            TextField(tr("למשל: ביקור אצל הרופא", "For example: doctor’s visit"), text: $newTitle)
            Button(tr("שמירה", "Save")) {
                guard viewModel.renameConversation(id: sessionID, title: newTitle) else {
                    nameRefused = true
                    return
                }
                let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                record?.title = trimmed.isEmpty ? nil : trimmed
                // A reading made before the name was saved doesn't take it
                // away when it comes back; the one after it brings back
                // anything that reading had, such as a star.
                rereads.changed()
                refreshAfterChange()
                // The list behind this screen shows the name too.
                onHistoryChanged()
            }
            Button(tr("ביטול", "Cancel"), role: .cancel) {}
        } message: {
            Text(tr("השם יופיע ברשימת השיחות, ואפשר יהיה לחפש לפיו.", "The name will appear in the conversations list, and you’ll be able to search by it."))
        }
        .starNotChangedAlert(isPresented: $starRefused)
        .nameNotSavedAlert(isPresented: $nameRefused)
        .alert(tr("המחיקה נכשלה", "Deletion failed"), isPresented: $deleteFailed) {
            Button(tr("סגירה", "Close"), role: .cancel) {}
        } message: {
            Text(tr("מה שלא נמחק עדיין שמור בטלפון. אפשר לנסות שוב.", "What wasn’t deleted is still saved on the phone. You can try again."))
        }
        .confirmationDialog(tr("למחוק את השיחה הזו?", "Delete this conversation?"), isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button(tr("מחיקה", "Delete"), role: .destructive) {
                do {
                    try viewModel.deleteConversation(id: sessionID)
                    onHistoryChanged()
                    dismiss()
                } catch {
                    viewModel.noteDeleteFailure(error)
                    deleteFailed = true
                }
            }
            Button(tr("ביטול", "Cancel"), role: .cancel) {}
        } message: {
            Text(HistoryView.separateClipsNote())
        }
        .task(id: readTries) {
            await load()
            // The conversation still being captioned keeps growing on disk
            // (the autosave loop writes it roughly every 20s) while this
            // screen stays open; every other, closed conversation's saved
            // copy never changes again, so there's nothing to re-read.
            guard hasLoaded, viewModel.isCurrentConversation(sessionID) else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                guard !Task.isCancelled else { return }
                await refresh()
            }
        }
    }

    /// Re-reads this conversation's saved state, leaving scroll position,
    /// the current search-match index, and any in-progress rename alone --
    /// only `load()` (once, at open) sets those.
    ///
    /// A file that is there but can't be read just now (a read error, or
    /// iOS keeping it locked) leaves everything as shown. Read as no
    /// conversation, the open one turned into "Conversation not found" right
    /// after the fix sheet said to try again in a moment, and there was
    /// nothing left to try again from without leaving the screen.
    ///
    /// Each reading is numbered as it reads the file, and one is shown only
    /// when no reading that read the file after it has been shown. Shown as
    /// each came back, a reading of the file made just before a star, a name
    /// or a fix was saved could come back after that change's own reading:
    /// the star went away (and the next tap starred the line again), or the
    /// name or the fix seemed to vanish, until the next reading. Numbered as
    /// each began, one begun later that read the file first, before a star
    /// was saved, could come back after one that waited for a free thread
    /// and read the star, and take it away again. A reading that comes back
    /// after the screen closed, or after a newer change took its place, is
    /// not shown.
    private func refresh() async {
        await rereads.read(reread, show: show)
    }

    /// Read again after a star, a fix or a name. Not read just now, it is
    /// read again every few seconds until it reads, a reading begun after it
    /// has been shown, or the screen closes: a closed conversation is never
    /// read again by itself, so it kept the line as it was before the change
    /// until it was opened again. A newer change's reading takes its place.
    private func refreshAfterChange() {
        rereading?.cancel()
        rereading = Task { await rereads.afterChange(reread, show: show) }
    }

    private func reread(_ reads: @escaping @Sendable () -> Void) async -> Loaded? {
        let read = viewModel.savedConversation
        let id = sessionID
        let query = searchQuery
        let language = viewModel.settings.languageCode
        return await Task.detached(priority: .utility) { () -> Loaded? in
            reads()
            do {
                return try Loaded(record: read(id), query: query, languageCode: language)
            } catch {
                return nil
            }
        }.value
    }

    private func show(_ loaded: Loaded) {
        extrasTask?.cancel()
        extrasTask = nil
        record = loaded.record
        stats = loaded.stats
        selectedMatch = Self.position(of: selectedMatch, from: matches, in: loaded.lineIndex.matches)
        lineIndex = loaded.lineIndex
        timeMarks = loaded.timeMarks
    }

    /// Where "next" stands once the lines it steps through are loaded
    /// again (a star added or taken away): on the line it showed if that
    /// is still one of them, else on none yet, so the next tap starts from
    /// the first. Kept as it was, the button read "Next starred (3 of 2)".
    static func position(of index: Int?, from old: [UUID], in new: [UUID]) -> Int? {
        guard let index, old.indices.contains(index) else { return nil }
        return new.firstIndex(of: old[index])
    }

    /// Everything the screen shows about one saved conversation, worked
    /// out together off the main thread. The conversation is read as it
    /// will be saved: read from its file, a word fixed while the phone was
    /// full kept its old words here though the fix sheet had said it was
    /// done, and the person fixed the same word again.
    nonisolated private struct Loaded: Sendable {
        let record: TranscriptSessionRecord?
        let stats: ConversationStats?
        let lineIndex: HistoryDetailIndex
        let timeMarks: Set<UUID>

        init(record loaded: TranscriptSessionRecord?, query: String, languageCode: String) {
            record = loaded
            guard let loaded,
                  let extras = HistoryOpening.extras(of: loaded, query: query, languageCode: languageCode, isCancelled: { false })
            else {
                stats = nil
                lineIndex = HistoryDetailIndex()
                timeMarks = []
                return
            }
            stats = extras.stats
            let searching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            lineIndex = HistoryDetailIndex(segments: loaded.segments, isSearch: searching)
                .updating(matches: extras.matches, numberLineIDs: extras.numberLineIDs)
            timeMarks = CaptionLayout.timeMarkedLineIDs(in: loaded.segments)
        }
    }

    /// Loaded and summarised once, off the main thread: a long
    /// conversation's words shouldn't be counted on every redraw, or hold
    /// up the screen sliding in.
    ///
    /// A file that is there but can't be read just now says so and is read
    /// again every few seconds, until it reads, as a conversation or as one
    /// that is gone, or the screen closes. Taken for no conversation, it said
    /// "Conversation not found", as if it had been deleted, and one no longer
    /// being captioned is never read again.
    private func load() async {
        guard !hasLoaded else { return }
        let read = viewModel.savedConversation
        let id = sessionID
        let query = searchQuery
        let language = viewModel.settings.languageCode
        #if DEBUG
        if VoiceOverWalkFixtures.steps.contains("slowHistory") {
            try? await Task.sleep(for: .seconds(12))
        }
        #endif
        let searching = isSearch
        let opening: (screen: HistoryOpening.FirstScreen, index: HistoryDetailIndex)?
        do {
            opening = try await HistoryReadRetry.untilRead(unreadable: { cantRead = true }) {
                try await Task.detached(priority: .userInitiated) {
                    try read(id).map { record in
                        let screen = HistoryOpening.firstScreen(of: record, query: query)
                        let index = HistoryDetailIndex(segments: record.segments, matches: screen.matches, isSearch: searching)
                        return (screen: screen, index: index)
                    }
                }.value
            }
        } catch {
            return
        }
        cantRead = false
        let first = opening?.screen
        record = first?.record
        stats = nil
        lineIndex = opening?.index ?? HistoryDetailIndex()
        timeMarks = first?.timeMarks ?? []
        // Search opens at the first match. If the current match disappears,
        // the next tap must visit the first remaining match before advancing.
        let target = searching ? first?.firstMatch : initialLineID
        selectedMatch = target.flatMap { matches.firstIndex(of: $0) }
        #if DEBUG
        let focusWasOnTheWait = waitHasFocus || VoiceOverWalkFixtures.steps.contains("focusOnWait")
        #else
        let focusWasOnTheWait = waitHasFocus
        #endif
        hasLoaded = true
        guard let shown = first?.record else { return }
        let opensAtALine = HistoryOpening.opensAtALine(query: query, firstMatch: first?.firstMatch, initialLineID: initialLineID)
        if let line = HistoryOpening.lineToFocusOnArrival(in: shown, focusWasOnTheWait: focusWasOnTheWait, opensAtALine: opensAtALine) {
            focusLine(line, keepingMovedFocus: true)
        }
        extrasTask = Task { await loadExtras(of: shown, query: query, languageCode: language) }
    }

    /// The summary, every match and the numbers come after the lines are
    /// on screen, worked out off the main thread. The line the person is
    /// reading is kept where it is when they arrive and push the lines down.
    private func loadExtras(of shown: TranscriptSessionRecord, query: String, languageCode: String) async {
        let firstIndex = lineIndex
        let work = Task.detached(priority: .utility) {
            HistoryOpening.extras(of: shown, query: query, languageCode: languageCode, isCancelled: { Task.isCancelled })
                .map { extras in
                    (stats: extras.stats, index: firstIndex.updating(matches: extras.matches, numberLineIDs: extras.numberLineIDs))
                }
        }
        let extras = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        guard !Task.isCancelled, let extras else { return }
        let reading = HistoryPlace.keeping(rows: Array(visibleLines.rows.values), firstID: shown.segments.first?.id, firstRestTop: visibleLines.firstRestTop ?? 0, viewportHeight: visibleLines.viewportHeight)
        stats = extras.stats
        selectedMatch = Self.position(of: selectedMatch, from: matches, in: extras.index.matches)
        lineIndex = extras.index
        if let reading {
            placeRequest = PlaceRequest(place: reading, viewportHeight: visibleLines.viewportHeight, serial: (placeRequest?.serial ?? 0) + 1)
        }
    }
}

private struct SavedLineHighlight: View {
    @Environment(\.colorScheme) private var colorScheme
    let isSelected: Bool
    let showsField: Bool

    var body: some View {
        OzenPalette.card
            .overlay {
                if showsField { Color(rgb: CaptionColors.highlightField(onDark: colorScheme == .dark)) }
            }
            .overlay(alignment: .leading) {
                if isSelected {
                    Capsule()
                        .fill(Color.primary)
                        .frame(width: 4)
                        .padding(.vertical, 8)
                        .padding(.leading, 6)
                }
            }
            .accessibilityHidden(true)
    }
}

/// Keep the words in one column in the transcript and both jump lists.
/// Only the short details above them compete for a place on the same line.
struct SavedLineContent: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var starPulse = false
    let segment: SavedSegment
    let slots: SpeakerColorSlots
    let time: String?
    let showsSpeaker: Bool
    let isUncertain: Bool
    let languageCode: String
    let lineSize: Double
    let emphasizeNumbers: Bool
    var linkingPhoneNumbers = false

    nonisolated static func preview(of saved: SavedSegment) -> SavedSegment {
        var line = saved
        line.isStarred = false
        if let name = line.speakerName,
           name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || TranscriptSessionSummary.isGenericLabel(name) {
            line.speakerName = nil
        }
        return line
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if time != nil || (showsSpeaker && segment.speakerName != nil) || segment.isStarred || isUncertain {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) { details }
                    VStack(alignment: .leading, spacing: 4) { details }
                }
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            }
            Text(
                caption: CaptionLayout.displayText(segment.text, languageCode: languageCode),
                emphasizingNumbers: emphasizeNumbers,
                languageCode: languageCode,
                size: lineSize,
                numberColor: nil,
                linkingPhoneNumbers: linkingPhoneNumbers
            )
            .font(.system(size: lineSize, weight: .medium))
            .foregroundStyle(OzenPalette.ink)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
        }
        .lineLimit(nil)
        .overlay(alignment: .leading) {
            if segment.isStarred {
                Capsule().fill(Color.yellow.readable(on: colorScheme)).frame(width: 4)
                    .padding(.leading, -10)
            }
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .environment(\.layoutDirection, CaptionLayout.readsRightToLeft(segment.text, languageCode: languageCode) ? .rightToLeft : .leftToRight)
        .onChange(of: segment.isStarred) { _, starred in
            if starred && !reduceMotion { starPulse.toggle() }
        }
    }

    @ViewBuilder private var details: some View {
        if segment.isStarred || isUncertain {
            HStack(spacing: 6) {
                if segment.isStarred {
                    Image(systemName: "star.fill")
                        .foregroundStyle(Color.yellow.readable(on: colorScheme))
                        .symbolEffect(.bounce, value: starPulse)
                }
                if isUncertain {
                    Image(systemName: "questionmark.circle")
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityHidden(true)
        }
        if let time {
            Text(time)
                .monospacedDigit()
                .foregroundStyle(.readable(.secondary))
        }
        if showsSpeaker, let name = segment.speakerName {
            Text(name)
                .fontWeight(.semibold)
                .foregroundStyle(SpeakerColor.color(forClusterID: segment.speakerClusterID, speakerName: name, slots: slots, on: colorScheme))
        }
    }
}

/// One line under "numbers said": who said it, when known, and the line
/// with its numbers standing out. "3 pills" means more with "the doctor" on it.
struct NumberLineLabel: View {
    let segment: SavedSegment
    let isUncertain: Bool
    let languageCode: String
    let slots: SpeakerColorSlots

    // The emphasized numbers grow with the .body text around them. Fixed
    // sizes (17, or 34 at accessibility sizes) fell behind .body from xLarge
    // to xxxLarge and again from AX3 up, drawing the numbers smaller than the
    // sentence instead of standing out.
    @ScaledMetric(relativeTo: .body) private var numberSize: Double = 17

    var body: some View {
        SavedLineContent(
            segment: SavedLineContent.preview(of: segment), slots: slots, time: nil, showsSpeaker: true,
            isUncertain: isUncertain, languageCode: languageCode, lineSize: numberSize, emphasizeNumbers: true
        )
    }

    var accessibilityText: AttributedString {
        CaptionSpeechText.label(
            whole: SavedLineSpeech.label(for: SavedLineContent.preview(of: segment), time: nil, uncertain: isUncertain),
            endingWith: segment.text,
            languageCode: languageCode
        )
    }
}

/// Who said how much, at the top of a saved conversation.
private struct ConversationSummarySection: View {
    @Environment(\.colorScheme) private var colorScheme
    let stats: ConversationStats
    let slots: SpeakerColorSlots

    // An enrolled name can be long enough to need a separate line
    // even at the regular text size.
    @ViewBuilder private func speakerStat(_ speaker: SpeakerShare) -> some View {
        Text(speaker.name)
            .fontWeight(.semibold)
            .frame(maxWidth: .infinity, alignment: .leading)
        Text("\(ConversationStats.wordsText(speaker.words)) · \(Int((stats.wordFraction(of: speaker) * 100).rounded()))%")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .monospacedDigit()
    }

    var body: some View {
        HistorySection(title: tr("סיכום", "Summary"), disclosureID: "historySummaryDisclosure", disclosureOverride: true) {
            Text(stats.hebrewSummary)
                .font(.headline)

            ForEach(stats.speakers) { speaker in
                VStack(alignment: .leading, spacing: 6) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 12) { speakerStat(speaker) }
                        VStack(alignment: .leading, spacing: 4) { speakerStat(speaker) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    ProgressView(value: stats.wordFraction(of: speaker))
                        .tint(SpeakerColor.color(forClusterID: speaker.clusterID, speakerName: speaker.name, slots: slots, on: colorScheme))
                        .accessibilityHidden(true)
                }
                .accessibilityElement(children: .combine)
            }

            if stats.wordsPerMinute > 0 {
                LabeledContent(tr("קצב דיבור", "Speaking pace"), value: ConversationStats.paceText(stats.wordsPerMinute))
            }
            LabeledContent(tr("חילופי דוברים", "Speaker turns"), value: "\(stats.totalTurns)")
            if let longest = stats.longestTurn, stats.speakers.count > 1 {
                LabeledContent(tr("הדיבור הארוך ביותר", "Longest turn"), value: "\(longest.speakerName) · \(ConversationStats.wordsText(longest.words))")
            }
        } footer: {
            EmptyView()
        }
    }
}

/// One saved caption line: the time now and then, the speaker at the start
/// of their turn, a star, and the question mark for an unsure line.
private struct SavedLineRow: View {
    @Environment(\.openURL) private var openURL
    let segment: SavedSegment
    let showsSpeaker: Bool
    let slots: SpeakerColorSlots
    let showsTime: Bool
    let recordingStart: TimeInterval?
    let utcOffsetSeconds: Int?
    let markUncertain: Bool
    let engine: TranscriptionEngineKind
    let model: String?
    let fontSize: Double
    let emphasizeNumbers: Bool
    let isMatch: Bool
    /// The spoken language's code, for a line with no letters of its own.
    let languageCode: String
    @ScaledMetric(relativeTo: .body) private var bodySize: Double = 17

    private var lineSize: Double { DisplayPreferences.savedLineSize(captionSize: fontSize, bodySize: bodySize) }

    var body: some View {
        SavedLineContent(
            segment: segment, slots: slots, time: showsTime ? timeText : nil,
            showsSpeaker: showsSpeaker,
            isUncertain: isUncertain, languageCode: languageCode, lineSize: lineSize,
            emphasizeNumbers: emphasizeNumbers, linkingPhoneNumbers: true
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityText))
        .accessibilityHint(isMatch ? tr("מכילה את מה שחיפשתם", "Contains what you searched for") : "")
        .accessibilityActions {
            ForEach(PhoneNumbers.matches(in: segment.text), id: \.dialable) { phone in
                if let url = phone.url {
                    Button(tr("להתקשר ל־%1", "Call %1", args: ["\(PhoneNumbers.spokenForm(phone, in: segment.text))"])) { openURL(url) }
                }
            }
        }
    }

    private var isUncertain: Bool {
        markUncertain && CaptionConfidence.isUncertain(segment, engine: engine, model: model)
    }

    private var timeText: String {
        if let recordingStart { return TranscriptFormats.clock(segment.startTimestamp - recordingStart) }
        return Date(timeIntervalSince1970: segment.startTimestamp).formatted(inAppLanguage: .omitted, time: .shortened, utcOffsetSeconds: utcOffsetSeconds)
    }

    private var spokenTimeText: String {
        if let recordingStart { return ConversationStats.spokenDuration(segment.startTimestamp - recordingStart) }
        return timeText
    }

    /// VoiceOver hears the time the screen shows above the line (a
    /// position in a recording as words), and no
    /// "Unknown speaker:" before every line of an unrecognised voice.
    private var accessibilityText: AttributedString {
        CaptionSpeechText.label(
            whole: SavedLineSpeech.label(for: segment, time: showsTime ? spokenTimeText : nil, uncertain: isUncertain),
            endingWith: segment.text,
            languageCode: languageCode
        )
    }
}
