import SwiftUI
import OzenKit
import OzenPlatform

/// Pick, download, and delete Whisper models. Selecting one restarts the
/// pipeline; the download's progress shows both here and in the main
/// screen's status control, so leaving this screen doesn't hide it.
struct ModelManagerView: View {
    @Bindable var viewModel: LiveCaptionViewModel
    @State private var installed: Set<String> = []
    /// Downloads that were cut off: files on disk, not yet a model.
    @State private var partial: Set<String> = []
    @State private var sizesOnDisk: [String: Int64] = [:]
    @State private var totalOnDisk: Int64?
    @State private var storageRequest = 0
    /// Room left on the phone, so a model that won't fit says so before
    /// it's picked.
    @State private var freeBytes: Int64?
    @State private var pendingDelete: WhisperModelOption?
    /// A model still to download, picked while captions run: they stop
    /// until it has arrived, which can be minutes, so that is asked first.
    @State private var pendingSwitch: WhisperModelOption?
    @State private var deleteFailed = false
    /// Downloads going on with no captions running, by variant.
    @State private var backgroundProgress: [String: Double] = [:]
    @State private var backgroundChecking: Set<String> = []

    private let store = WhisperModelStore()

    var body: some View {
        List {
            phoneSection
            Section {
                if let note = PhoneModelLanguage.everyModelNote(for: viewModel.settings.spokenLanguage) {
                    Text(note)
                        .accessibilityIdentifier("modelLanguageNote")
                }
                if totalOnDisk == nil {
                    ProgressView().accessibilityLabel(tr("מודלים", "Models"))
                } else {
                    ForEach(DeviceModelAdvisor.ordered(for: viewModel.settings.spokenLanguage, on: viewModel.settings.deviceModelCheck)) { option in
                        row(for: option)
                    }
                }
            } header: {
                Text(tr("מודלים", "Models"))
            } footer: {
                if let totalOnDisk {
                    Text(tr("המודלים יורדים פעם אחת ונשמרים בטלפון (הם לא מגובים ב־iCloud). המקום שהם תופסים: %1.", "Downloaded once and saved on the phone (not backed up to iCloud). Total space: %1.", args: ["\(Self.format(bytes: totalOnDisk))"]) + (freeBytes.map { " " + tr("פנוי בטלפון: %1.", "Free on the phone: %1.", args: ["\(Self.format(bytes: $0))"]) } ?? ""))
                }
            }
        }
        .accessibilityIdentifier("modelManagerScreen")
        .navigationTitle(tr("מודל הדיבור בטלפון", "Speech model on the phone"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: storageRequest) { await readStorage() }
        .task { await viewModel.testThisPhone() }
        .task { await followBackgroundDownloads() }
        .onChange(of: viewModel.phase.step) { _, _ in refresh() }
        .onChange(of: viewModel.backupModelProgress == nil) { _, _ in refresh() }
        .confirmationDialog(
            tr("למחוק את המודל ״\u{2068}%1\u{2069}״ מהטלפון?", "Delete %1 from the phone?", args: ["\(pendingDelete?.displayName ?? "")"]),
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button(tr("מחיקה", "Delete"), role: .destructive) {
                if let option = pendingDelete { delete(option) }
            }
            Button(tr("ביטול", "Cancel"), role: .cancel) {}
        } message: {
            if let option = pendingDelete, option.variant == viewModel.settings.whisperModelVariant {
                // The picked one: the next time it has to load (the next
                // launch, say) it downloads all over again first, which
                // with no Wi-Fi nearby is a long wait nobody expects.
                Text(tr("זה המודל שנבחר. בפעם הבאה שהוא ייטען, למשל כשהאפליקציה תיפתח מחדש, יהיה צריך להוריד אותו שוב (%1) לפני שיופיעו כתוביות.", "This is the selected model. Next time it needs to load, for example when the app reopens, it will download again (%1) before there are captions.", args: ["\(option.sizeLabel)"]))
            } else {
                Text(tr("אפשר להוריד אותו שוב בכל עת.", "It can be downloaded again anytime."))
            }
        }
        .asksBeforeSwitchingModel($pendingSwitch, viewModel: viewModel)
        .alert(tr("המחיקה נכשלה", "Delete failed"), isPresented: $deleteFailed) {
            Button(tr("סגירה", "Close"), role: .cancel) {}
        } message: {
            Text(tr("מה שלא נמחק עדיין שמור בטלפון. אפשר לנסות שוב.", "What wasn’t deleted is still saved on the phone. You can try again."))
        }
    }

    private var phoneSection: some View {
        Section {
            Button {
                Task { await viewModel.testThisPhone() }
            } label: {
                Label(tr("בדיקת הטלפון הזה", "Test this phone"), systemImage: "speedometer")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("modelManagerTestPhone")
            if let check = viewModel.settings.deviceModelCheck {
                if let measured = check.measurement, measured.passes >= DeviceModelAdvisor.minimumMeasuredPasses {
                    Text(tr("נמדד בטלפון הזה: כ־%1 שניות לכל עדכון עם המודל ״\u{2068}%2\u{2069}״.", "Timed on this phone: about %1 seconds per update with %2.", args: ["\(NumberText.decimal(measured.averageSeconds, places: 1))", "\(WhisperModelCatalog.option(for: measured.variant)?.displayName ?? measured.variant)"]))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let chosen = WhisperModelCatalog.option(for: viewModel.settings.whisperModelVariant) {
                    FitLabel(fit: DeviceModelAdvisor.fit(of: chosen, on: check), model: chosen.displayName)
                }
                let recommended = viewModel.settings.recommendedWhisperVariant
                if recommended != viewModel.settings.whisperModelVariant,
                   let chosen = WhisperModelCatalog.option(for: viewModel.settings.whisperModelVariant),
                   DeviceModelAdvisor.warns(about: DeviceModelAdvisor.fit(of: chosen, on: check)),
                   let option = WhisperModelCatalog.option(for: recommended) {
                    Button {
                        Task {
                            if await viewModel.acceptBetterModelOffer() { pendingSwitch = option }
                        }
                    } label: {
                        Label(tr("המודל הזה לא עומד בקצב הדיבור בטלפון הזה. הקישו כדי לעבור למודל ״\u{2068}%1\u{2069}״, %2", "This model falls behind the speech on this phone. Tap to switch to %1, %2", args: ["\(option.displayName)", "\(option.sizeLabel)"]), systemImage: "arrow.triangle.swap")
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("modelManagerSwitchToLighter")
                }
            }
        } header: {
            Text(tr("בחירת מודל הדיבור", "Choose the speech model"))
        } footer: {
            Text(tr("הרשימה מבוססת על המודלים שידוע שפועלים בדגם הטלפון הזה. אחרי שהכתוביות פעלו כדקה, אפשר לבדוק שוב כדי להוסיף מדידות זמן אמיתיות.", "The list is based on which models are known to run on this model of phone. After captions have run for about a minute, test again to add real timings."))
        }
    }

    @ViewBuilder
    private func ratings(for option: WhisperModelOption) -> some View {
        let speed = RatingDots(label: tr("מהירות", "Speed"), value: option.speed)
        if viewModel.settings.spokenLanguage == .hebrew {
            let hebrew = RatingDots(label: tr("עברית", "Hebrew"), value: option.hebrewQuality)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) {
                    hebrew
                    speed
                }
                .fixedSize()
                VStack(alignment: .leading, spacing: 6) {
                    hebrew
                    speed
                }
            }
        } else {
            speed
        }
    }

    private func row(for option: WhisperModelOption) -> some View {
        let isSelected = option.variant == viewModel.settings.whisperModelVariant
        let isInstalled = installed.contains(option.variant)
        let isPartial = partial.contains(option.variant)
        let transfer = ModelTransferStatus(
            variant: option.variant, preparation: viewModel.phase.preparationProgress,
            backup: option.variant == viewModel.backupModelVariant ? viewModel.backupModelProgress : nil,
            background: backgroundProgress[option.variant], backgroundChecking: backgroundChecking.contains(option.variant)
        )
        // Picking it would stop captions that work for a download with no
        // room to land; the row says why instead.
        let storage = viewModel.failedModelDownloads.rowStorage(
            option, installed: isInstalled, selected: isSelected, partial: isPartial,
            onDiskBytes: sizesOnDisk[option.variant] ?? 0, availableBytes: freeBytes
        )
        let offLimits = WhisperModelCatalog.isOffLimits(option, for: viewModel.settings.spokenLanguage, isSelected: isSelected)
        let disabled = storage == .block || offLimits

        return Button {
            Task {
                if await viewModel.modelRowTapped(option.variant, isInstalled: isInstalled) { pendingSwitch = option }
            }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                ModelRowHeading(option: option, settings: viewModel.settings)

                status(for: option, transfer: transfer, storage: storage, offLimits: offLimits)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)

                if !offLimits {
                    if let check = viewModel.settings.deviceModelCheck {
                        FitLabel(fit: DeviceModelAdvisor.fit(of: option, on: check))
                    }
                    ratings(for: option)
                }

                ModelRowNotes(option: option, language: viewModel.settings.spokenLanguage, offLimits: offLimits)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .foregroundStyle(.primary)
        .disabled(disabled)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if (isInstalled || isPartial) && transfer == .idle && !(isSelected && (viewModel.isListening || viewModel.phase == .paused || viewModel.phase.isTransitioning)) {
                Button(role: .destructive) {
                    pendingDelete = option
                } label: {
                    Label(tr("מחיקה", "Delete"), systemImage: "trash")
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private func status(
        for option: WhisperModelOption, transfer: ModelTransferStatus,
        storage: FailedModelDownloads.RowStorage, offLimits: Bool
    ) -> some View {
        switch transfer {
        case .checking:
            busy(tr("בודקים את הקובץ…", "Checking the file…"))
        case .downloading(nil):
            busy(tr("מורידים את המודל", "Downloading the model"))
        case .downloading(let fraction?):
            VStack(alignment: .leading, spacing: 6) {
                let percent = Int((fraction * 100).rounded())
                Text(tr("מורידים… %1%", "Downloading… %1%", args: ["\(percent)"]))
                    .fontWeight(.semibold)
                    .monospacedDigit()
                ProgressView(value: fraction)
                    .progressViewStyle(.linear)
                    .accessibilityHidden(true)
                if viewModel.phase.preparationProgress?.detail == option.variant,
                   let seconds = viewModel.pipeline.downloadSecondsRemaining {
                    Text(PhasePresentation.remainingText(seconds: seconds))
                        .foregroundStyle(.secondary)
                }
            }
        case .idle:
            let size = sizesOnDisk[option.variant].map { Self.format(bytes: $0) }
            if installed.contains(option.variant) {
                let actual = size.map { " " + tr("· %1 בפועל", "· %1 actual", args: ["\($0)"]) } ?? ""
                statusLabel(tr("מותקן", "Installed") + actual, symbol: "internaldrive")
                    .foregroundStyle(.readable(.green))
            } else if offLimits {
                if partial.contains(option.variant), let size {
                    statusLabel(tr("הורדה שלא הושלמה, %1 בטלפון", "Unfinished download, %1 on the phone", args: ["\(size)"]), symbol: "exclamationmark.arrow.circlepath")
                }
            } else if storage != .available {
                statusLabel(tr("אין מספיק מקום בטלפון", "Not enough room on the phone"), symbol: "externaldrive.badge.exclamationmark")
                    .foregroundStyle(.readable(.red))
            } else if viewModel.failedModelDownloads.showsRetry(option.variant, disabled: offLimits) {
                statusLabel(CaptionProblemText.modelDownloadFailed(modelWasRemoved: false) + " · " + tr("הקישו כדי לנסות שוב", "Tap to try again"), symbol: "exclamationmark.triangle")
                    .foregroundStyle(.readable(.red))
            } else if partial.contains(option.variant) {
                let downloaded = size.map { " " + tr("· %1 כבר הורדו", "· %1 already downloaded", args: ["\($0)"]) } ?? ""
                statusLabel(tr("ההורדה נקטעה · תמשיך מהמקום שבו נעצרה כשהמודל ייבחר", "Download interrupted · will resume from where it stopped when selected") + downloaded, symbol: "exclamationmark.arrow.circlepath")
                    .foregroundStyle(.readable(.orange))
            } else if option.variant == viewModel.settings.whisperModelVariant {
                statusLabel(tr("נבחר · יירד כשהכתוביות יופעלו", "Selected · downloads when captions start"), symbol: "clock")
            } else {
                statusLabel(tr("יורד כשבוחרים בו", "Downloads when selected"), symbol: "icloud.and.arrow.down")
            }
        }
    }

    private func busy(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            ProgressView().accessibilityHidden(true)
            Text(text).fontWeight(.semibold)
        }
    }

    private func statusLabel(_ text: String, symbol: String) -> some View {
        Label {
            Text(text).fontWeight(.medium)
        } icon: {
            Image(systemName: symbol).accessibilityHidden(true)
        }
    }

    private func refresh() {
        storageRequest += 1
    }

    // A phase change or a completed deletion invalidates any older scan.
    // Keep the last complete list on screen while the new one is read.
    private func readStorage() async {
        let request = storageRequest
        let downloading = viewModel.phase.preparationProgress.flatMap { $0.stage == .downloadingModel || $0.stage == .checkingModel ? $0.detail : nil }
        let background = Set(backgroundProgress.keys)
        let result = await Task.detached(priority: .userInitiated) { [store] in
            let complete = Set(store.installedVariants())
            let interrupted = Set(WhisperModelCatalog.options.map(\.variant).filter { variant in
                !complete.contains(variant) && variant != downloading && !background.contains(variant) && store.state(of: variant) == .partial
            })
            let sizes = Dictionary(uniqueKeysWithValues: complete.union(interrupted).map { ($0, store.sizeOnDisk(of: $0)) })
            return (complete, interrupted, sizes, store.totalSizeOnDisk(), DeviceStorage.availableBytes())
        }.value
        guard !Task.isCancelled, request == storageRequest else { return }
        (installed, partial, sizesOnDisk, totalOnDisk, freeBytes) = result
        viewModel.modelsInstalled(installed)
    }

    /// A download goes on after the captions that started it stop, so
    /// starting them again can join it. Its row said "Download
    /// interrupted" all the while; it shows its progress instead.
    private func followBackgroundDownloads() async {
        while !Task.isCancelled {
            var running: [String: Double] = [:]
            var checking: Set<String> = []
            for option in WhisperModelCatalog.options {
                if let fraction = await store.downloadProgress(variant: option.variant) {
                    running[option.variant] = fraction
                    if await store.isChecking(variant: option.variant) { checking.insert(option.variant) }
                }
            }
            if checking != backgroundChecking { backgroundChecking = checking }
            if running != backgroundProgress {
                let changed = Set(running.keys) != Set(backgroundProgress.keys)
                backgroundProgress = running
                if changed { refresh() }
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private func delete(_ option: WhisperModelOption) {
        Task {
            do {
                viewModel.modelBeingDeleted(option.variant)
                try await store.delete(variant: option.variant)
                viewModel.clearModelDownloadFailure(option.variant)
            } catch {
                viewModel.noteDeleteFailure(error)
                deleteFailed = true
            }
            refresh()
        }
    }

    static func format(bytes: Int64) -> String {
        ByteSize.text(bytes)
    }
}

enum ModelTransferStatus: Equatable {
    case idle
    case checking
    case downloading(Double?)

    init(
        variant: String, preparation: EnginePreparationProgress?,
        backup: Double? = nil, background: Double? = nil, backgroundChecking: Bool = false
    ) {
        let current = preparation?.detail == variant ? preparation : nil
        if backgroundChecking || current?.stage == .checkingModel {
            self = .checking
        } else if current?.stage == .downloadingModel || backup != nil || background != nil {
            let foreground = current?.stage == .downloadingModel ? current?.fraction : nil
            let fraction = backup ?? foreground ?? background
            self = .downloading(fraction.flatMap { $0.isFinite ? min(1, max(0, $0)) : nil })
        } else {
            self = .idle
        }
    }
}

private struct RatingDots: View {
    let label: String
    let value: Int
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .footnote) private var dotSize: CGFloat = 8

    // Beside its dots, "Geschwindigkeit" broke in the middle of the word at
    // the largest text size.
    private var layout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 4))
    }

    var body: some View {
        layout {
            Text(label)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 3) {
                ForEach(1...5, id: \.self) { index in
                    Group {
                        if index <= value {
                            Circle().fill(Color.accentColor)
                        } else {
                            Circle().strokeBorder(Color.secondary, lineWidth: 1)
                        }
                    }
                    .frame(width: dotSize, height: dotSize)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("%1 %2 מתוך 5", "%1 %2 out of 5", args: ["\(label)", "\(value)"]))
    }
}
