import CoreTransferable
import SwiftUI
import UIKit
import OzenKit

nonisolated struct StarredLinesContent: Sendable {
    struct Section: Identifiable, Sendable {
        var group: StarredConversation
        let slots: SpeakerColorSlots
        var id: UUID { group.id }
    }

    private(set) var sections: [Section]

    init(_ lines: [StarredLine]) {
        sections = StarredConversation.grouping(lines).map { group in
            let slots = SpeakerColorSlots(group.lines.map { (clusterID: $0.segment.speakerClusterID, name: $0.segment.speakerName) })
            return Section(group: group, slots: slots)
        }
    }

    mutating func remove(_ line: StarredLine) {
        guard let index = sections.firstIndex(where: { $0.id == line.sessionID }) else { return }
        sections[index].group.lines.removeAll { $0.id == line.id }
        if sections[index].group.lines.isEmpty { sections.remove(at: index) }
    }

    static func caption(_ line: StarredLine) -> SavedSegment {
        var segment = line.segment
        segment.isStarred = false
        if let name = segment.speakerName,
           name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || TranscriptSessionSummary.isGenericLabel(name) {
            segment.speakerName = nil
        }
        return segment
    }

    func exportedText(marksUncertain: Bool) -> String {
        TranscriptHistoryStore.exportStarredText(
            sections.flatMap { $0.group.lines },
            utcOffsetAt: { TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: $0)) },
            marksUncertain: marksUncertain
        )
    }
}

// Only format the full transcript once the share sheet asks for the text.
private struct StarredLinesExport: Transferable, Sendable {
    let content: StarredLinesContent
    let marksUncertain: Bool

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: { (export: StarredLinesExport) in
            await Task.detached(priority: .userInitiated) {
                export.content.exportedText(marksUncertain: export.marksUncertain)
            }.value
        })
    }
}

/// Every starred line from every saved conversation, newest first: the
/// quick way back to "what did the doctor say about the pills".
struct StarredLinesView: View {
    @Environment(\.colorScheme) private var colorScheme
    let viewModel: LiveCaptionViewModel
    /// Something in saved history changed here (a deletion, a new name).
    let onHistoryChanged: () -> Void
    @State private var content = StarredLinesContent([])
    @State private var hasLoaded = false
    @State private var starRefused = false
    /// Reads can finish out of order: only the newest is shown, or an older
    /// read would bring back a line whose star had just come off.
    @State private var reads = 0
    @ScaledMetric(relativeTo: .body) private var bodySize: Double = 17

    private var lineSize: Double { DisplayPreferences.savedLineSize(captionSize: viewModel.display.fontSize, bodySize: bodySize) }

    var body: some View {
        Group {
            if !hasLoaded {
                ProgressView(tr("רק רגע", "Just a moment"))
            } else if content.sections.isEmpty {
                ContentUnavailableView(tr("אין שורות מסומנות", "No starred lines"), systemImage: "star", description: Text(tr("לחיצה ארוכה על שורה בזמן השיחה מסמנת אותה כחשובה.", "Press and hold a line during the conversation to mark it as important.")))
            } else {
                List {
                    ForEach(content.sections) { section in
                        Section {
                            ForEach(section.group.lines) { line in
                                NavigationLink {
                                    HistoryDetailView(viewModel: viewModel, sessionID: line.sessionID, initialLineID: line.id) {
                                        // Deleted from inside: both lists drop it.
                                        Task { await load() }
                                        onHistoryChanged()
                                    }
                                } label: {
                                    caption(line, slots: section.slots)
                                }
                                .accessibilityHint(tr("מעבר לשורה בשיחה", "Jump to this line in the conversation"))
                                .contextMenu {
                                    copyButton(line.segment.text)
                                    unstarButton(line)
                                }
                                .accessibilityActions {
                                    copyButton(line.segment.text)
                                    unstarButton(line)
                                }
                            }
                        } header: {
                            heading(section.group)
                        }
                    }
                }
            }
        }
        .accessibilityIdentifier("starredLinesScreen")
        .navigationTitle(tr("שורות מסומנות", "Starred lines"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !content.sections.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    let subject = tr("שורות מסומנות מתוך אוזן", "Starred lines from Ozen")
                    ShareLink(
                        item: StarredLinesExport(content: content, marksUncertain: viewModel.display.markUncertainLines),
                        subject: Text(subject),
                        preview: SharePreview(subject)
                    ) {
                        Label(tr("שיתוף", "Share"), systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
        .task { await load() }
        .starNotChangedAlert(isPresented: $starRefused)
    }

    private func caption(_ line: StarredLine, slots: SpeakerColorSlots) -> some View {
        let segment = StarredLinesContent.caption(line)
        let language = line.languageCode(orCurrent: viewModel.settings.languageCode)
        let uncertain = viewModel.display.markUncertainLines && line.isUncertain
        let time = Date(timeIntervalSince1970: segment.startTimestamp).formatted(
            inAppLanguage: .omitted, time: .shortened, utcOffsetSeconds: line.utcOffsetSeconds(at: segment.startTimestamp)
        )
        return VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    metadata(time, segment: segment, slots: slots)
                }
                VStack(alignment: .leading, spacing: 4) {
                    metadata(time, segment: segment, slots: slots)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if uncertain {
                    Image(systemName: "questionmark.circle")
                        .foregroundStyle(.secondary)
                }
                Text(
                    caption: CaptionLayout.displayText(segment.text, languageCode: language),
                    emphasizingNumbers: viewModel.display.emphasizeNumbers,
                    languageCode: language,
                    size: lineSize,
                    numberColor: nil
                )
                .font(.system(size: lineSize))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.vertical, 4)
        .environment(\.layoutDirection, CaptionLayout.readsRightToLeft(segment.text, languageCode: language) ? .rightToLeft : .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(CaptionSpeechText.label(
            whole: SavedLineSpeech.label(for: segment, time: time, uncertain: uncertain),
            endingWith: segment.text,
            languageCode: language
        )))
    }

    @ViewBuilder
    private func metadata(_ time: String, segment: SavedSegment, slots: SpeakerColorSlots) -> some View {
        Text(time)
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(.secondary)
        if let name = segment.speakerName {
            Text(name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(SpeakerColor.color(forClusterID: segment.speakerClusterID, speakerName: name, slots: slots, on: colorScheme))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func copyButton(_ text: String) -> some View {
        Button {
            UIPasteboard.general.string = CaptionLayout.copiedText(text)
        } label: {
            Label(tr("העתקה", "Copy"), systemImage: "doc.on.doc")
        }
    }

    /// A named conversation's heading says its name over its day and time,
    /// read as one heading.
    private func heading(_ group: StarredConversation) -> some View {
        let day = HistoryDays.heading(startedAt: group.startedAt, utcOffsetSeconds: group.lines.first?.utcOffsetSeconds)
        return VStack(alignment: .leading, spacing: 4) {
            Text(group.title ?? day)
                .font(.headline)
                .foregroundStyle(.primary)
            if group.title != nil {
                Text(day)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .textCase(nil)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// The star can come off from here too: only Copy was offered, and
    /// taking a star away meant finding the line inside its conversation.
    private func unstarButton(_ line: StarredLine) -> some View {
        Button {
            // Off the list at once, so it can't be asked again (which would put
            // the star back); the read after brings it back if the star stayed.
            content.remove(line)
            if viewModel.toggleStarInHistory(sessionID: line.sessionID, segmentID: line.id, to: false) {
                Announcement.post(tr("הסימון הוסר", "Star removed"))
            } else {
                starRefused = true
            }
            onHistoryChanged()
            Task { await load() }
        } label: {
            Label(tr("הסרת הסימון", "Remove the star"), systemImage: "star.slash")
        }
    }

    private func load() async {
        reads += 1
        let read = reads
        let store = viewModel.historyStore
        let found = await Task.detached(priority: .userInitiated) { StarredLinesContent(store.starredLines()) }.value
        guard read == reads else { return }
        content = found
        hasLoaded = true
    }
}
