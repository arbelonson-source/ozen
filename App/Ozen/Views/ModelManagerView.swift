import SwiftUI
import OzenKit
import OzenPlatform

/// Pick, download, and delete Whisper models. Selecting one restarts the
/// pipeline; the download's progress shows both here and in the main
/// screen's status control, so leaving this screen doesn't hide it.
struct ModelManagerView: View {
    @Bindable var viewModel: LiveCaptionViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var files = ModelManagerFiles()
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
            modelSection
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

    private var modelSection: some View {
        Section {
            if let note = PhoneModelLanguage.everyModelNote(for: viewModel.settings.spokenLanguage) {
                Text(note)
                    .accessibilityIdentifier("modelLanguageNote")
            }
            if totalOnDisk == nil {
                activityIcon("hourglass").accessibilityLabel(tr("מודלים", "Models"))
            } else {
                if let freeBytes {
                    Label(tr("פנוי בטלפון: %1.", "Free on the phone: %1.", args: ["\(Self.format(bytes: freeBytes))"]), systemImage: "internaldrive")
                        .font(.subheadline.weight(.medium))
                        .monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(DeviceModelAdvisor.ordered(for: viewModel.settings.spokenLanguage, on: viewModel.settings.deviceModelCheck)) { option in
                    row(for: option)
                }
            }
        } header: {
            Text(tr("מודלים", "Models"))
        } footer: {
            if let totalOnDisk {
                Text(tr("המודלים יורדים פעם אחת ונשמרים בטלפון (הם לא מגובים ב־iCloud). המקום שהם תופסים: %1.", "Downloaded once and saved on the phone (not backed up to iCloud). Total space: %1.", args: ["\(Self.format(bytes: totalOnDisk))"]))
            }
        }
    }

    private var phoneSection: some View {
        Section {
            Button {
                Task { await viewModel.testThisPhone() }
            } label: {
                Label(tr("בדיקת הטלפון הזה", "Test this phone"), systemImage: "speedometer")
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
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
                    switchButton(for: option)
                }
            }
        } header: {
            Text(tr("בחירת מודל הדיבור", "Choose the speech model"))
        } footer: {
            Text(tr("הרשימה מבוססת על המודלים שידוע שפועלים בדגם הטלפון הזה. אחרי שהכתוביות פעלו כדקה, אפשר לבדוק שוב כדי להוסיף מדידות זמן אמיתיות.", "The list is based on which models are known to run on this model of phone. After captions have run for about a minute, test again to add real timings."))
        }
    }

    private func rowStorage(for option: WhisperModelOption) -> FailedModelDownloads.RowStorage {
        viewModel.failedModelDownloads.rowStorage(
            option, installed: files.installed.contains(option.variant),
            selected: option.variant == viewModel.settings.whisperModelVariant,
            partial: files.partial.contains(option.variant),
            onDiskBytes: files.sizes[option.variant] ?? 0, availableBytes: freeBytes
        )
    }

    private func switchButton(for option: WhisperModelOption) -> some View {
        let storage = totalOnDisk == nil ? nil : rowStorage(for: option)
        let offer = Self.switchOffer(
            for: option, storage: storage, onDiskBytes: files.sizes[option.variant] ?? 0, availableBytes: freeBytes
        )
        return Button {
            Task {
                guard totalOnDisk != nil, option.variant == viewModel.settings.recommendedWhisperVariant,
                      rowStorage(for: option) != .block else { return }
                if await viewModel.acceptBetterModelOffer() { pendingSwitch = option }
            }
        } label: {
            Label(offer.text, systemImage: storage == .block ? "externaldrive.badge.exclamationmark" : "arrow.triangle.swap")
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .disabled(!offer.enabled)
        .accessibilityIdentifier("modelManagerSwitchToLighter")
    }

    static func switchOffer(
        for option: WhisperModelOption, storage: FailedModelDownloads.RowStorage?,
        onDiskBytes: Int64, availableBytes: Int64?
    ) -> (text: String, enabled: Bool) {
        guard let storage else { return (option.displayName, false) }
        if storage == .block {
            let warning = storageWarning(for: option, onDiskBytes: onDiskBytes, availableBytes: availableBytes)
            return ("\(option.displayName) · \(warning)", false)
        }
        let prompt = tr("המודל הזה לא עומד בקצב הדיבור בטלפון הזה. הקישו כדי לעבור למודל ״\u{2068}%1\u{2069}״, %2", "This model falls behind the speech on this phone. Tap to switch to %1, %2", args: ["\(option.displayName)", "\(option.sizeLabel)"])
        return (prompt, true)
    }

    private func row(for option: WhisperModelOption) -> some View {
        let isSelected = option.variant == viewModel.settings.whisperModelVariant
        let isInstalled = files.installed.contains(option.variant)
        let isPartial = files.partial.contains(option.variant)
        let transfer = ModelTransferStatus(
            variant: option.variant, preparation: viewModel.phase.preparationProgress,
            backup: option.variant == viewModel.backupModelVariant ? viewModel.backupModelProgress : nil,
            background: backgroundProgress[option.variant], backgroundChecking: backgroundChecking.contains(option.variant)
        )
        // Picking it would stop captions that work for a download with no
        // room to land; the row says why instead.
        let storage = rowStorage(for: option)
        let offLimits = WhisperModelCatalog.isOffLimits(option, for: viewModel.settings.spokenLanguage, isSelected: isSelected)
        let inUse = isSelected && (viewModel.isListening || viewModel.phase == .paused || viewModel.phase.isTransitioning)
        let canDelete = (isInstalled || isPartial) && transfer == .idle && !inUse

        return VStack(alignment: .leading, spacing: 0) {
            Button {
                Task {
                    if await viewModel.modelRowTapped(option.variant, isInstalled: files.installed.contains(option.variant)) { pendingSwitch = option }
                }
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    ModelRowHeading(option: option, settings: viewModel.settings, offLimits: offLimits)
                    status(for: option, transfer: transfer, storage: storage, offLimits: offLimits)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                    if !offLimits {
                        ModelRatings(option: option, language: viewModel.settings.spokenLanguage)
                    }
                    ModelRowNotes(option: option, language: viewModel.settings.spokenLanguage, offLimits: offLimits)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(storage == .block || offLimits)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityIdentifier("modelManagerChoice-\(option.variant)")
            if canDelete {
                deleteButton(for: option)
            }
        }
        .listRowBackground(ModelSelectionBackground(selected: isSelected))
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if canDelete {
                Button(role: .destructive) {
                    pendingDelete = option
                } label: {
                    Label(tr("מחיקה", "Delete"), systemImage: "trash")
                }
            }
        }
    }

    private func deleteButton(for option: WhisperModelOption) -> some View {
        Button(role: .destructive) {
            pendingDelete = option
        } label: {
            Label(tr("מחיקה", "Delete"), systemImage: "trash")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.readable(.red))
                .fixedSize(horizontal: false, vertical: true)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .accessibilityLabel(tr("מחיקת המודל ״\u{2068}%1\u{2069}״", "Delete model “%1”", args: ["\(option.displayName)"]))
    }

    @ViewBuilder
    private func status(
        for option: WhisperModelOption, transfer: ModelTransferStatus,
        storage: FailedModelDownloads.RowStorage, offLimits: Bool
    ) -> some View {
        switch transfer {
        case .checking:
            VStack(alignment: .leading, spacing: 6) {
                busy(tr("בודקים את הקובץ…", "Checking the file…"), symbol: "doc.text.magnifyingglass")
                ModelTransferBar(fraction: 1)
            }
        case .downloading(nil):
            busy(tr("מורידים את המודל", "Downloading the model"), symbol: "arrow.down.circle")
        case .downloading(let fraction?):
            let current = viewModel.phase.preparationProgress
            let foreground = current?.stage == .downloadingModel && current?.detail == option.variant
            ModelDownloadMeter(fraction: fraction, secondsRemaining: foreground ? viewModel.pipeline.downloadSecondsRemaining : nil)
        case .idle:
            idleStatus(for: option, storage: storage, offLimits: offLimits)
        }
    }

    @ViewBuilder
    private func idleStatus(for option: WhisperModelOption, storage: FailedModelDownloads.RowStorage, offLimits: Bool) -> some View {
        let size = files.sizes[option.variant].map { Self.format(bytes: $0) }
        if files.installed.contains(option.variant) {
            let actual = size.map { " " + tr("· %1 בפועל", "· %1 actual", args: ["\($0)"]) } ?? ""
            statusLabel(tr("מותקן", "Installed") + actual, symbol: "internaldrive")
                .foregroundStyle(.readable(.green))
        } else if offLimits {
            if files.partial.contains(option.variant), let size {
                statusLabel(tr("הורדה שלא הושלמה, %1 בטלפון", "Unfinished download, %1 on the phone", args: ["\(size)"]), symbol: "exclamationmark.arrow.circlepath")
            }
        } else if storage != .available {
            let warning = Self.storageWarning(for: option, onDiskBytes: files.sizes[option.variant] ?? 0, availableBytes: freeBytes)
            statusLabel(warning, symbol: "externaldrive.badge.exclamationmark")
                .foregroundStyle(.readable(.red))
        } else if viewModel.failedModelDownloads.showsRetry(option.variant, disabled: offLimits) {
            statusLabel(CaptionProblemText.modelDownloadFailed(modelWasRemoved: false) + " · " + tr("הקישו כדי לנסות שוב", "Tap to try again"), symbol: "exclamationmark.triangle")
                .foregroundStyle(.readable(.red))
        } else if files.partial.contains(option.variant) {
            let downloaded = size.map { " " + tr("· %1 כבר הורדו", "· %1 already downloaded", args: ["\($0)"]) } ?? ""
            statusLabel(tr("ההורדה נקטעה · תמשיך מהמקום שבו נעצרה כשהמודל ייבחר", "Download interrupted · will resume from where it stopped when selected") + downloaded, symbol: "exclamationmark.arrow.circlepath")
                .foregroundStyle(.readable(.orange))
        } else if option.variant == viewModel.settings.whisperModelVariant {
            statusLabel(tr("נבחר · יירד כשהכתוביות יופעלו", "Selected · downloads when captions start"), symbol: "clock")
        } else {
            statusLabel(tr("יורד כשבוחרים בו", "Downloads when selected"), symbol: "icloud.and.arrow.down")
        }
    }

    static func storageWarning(for option: WhisperModelOption, onDiskBytes: Int64, availableBytes: Int64?) -> String {
        guard let missing = StorageSpaceGate.shortfallMegabytes(
            downloadMegabytes: option.remainingInstallMegabytes(onDiskBytes: onDiskBytes),
            availableBytes: availableBytes
        ) else { return tr("אין מספיק מקום בטלפון", "Not enough room on the phone") }
        return tr("צריך לפנות עוד %1", "Need to free up %1 more", args: ["\(PhasePresentation.sizeText(megabytes: missing))"])
    }

    @ViewBuilder
    private func activityIcon(_ symbol: String) -> some View {
        if reduceMotion {
            Image(systemName: symbol).foregroundStyle(OzenPalette.sky)
        } else {
            ProgressView().tint(OzenPalette.sky)
        }
    }

    private func busy(_ text: String, symbol: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            activityIcon(symbol).accessibilityHidden(true)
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
        let (installed, partial, sizes, total, available) = result
        files = ModelManagerFiles(installed: installed, partial: partial, sizes: sizes)
        totalOnDisk = total
        freeBytes = available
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
                // A tap before the next scan must ask before stopping live
                // captions to download this model again.
                files.remove(option.variant)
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

struct ModelManagerFiles {
    var installed: Set<String> = []
    var partial: Set<String> = []
    var sizes: [String: Int64] = [:]

    mutating func remove(_ variant: String) {
        installed.remove(variant)
        partial.remove(variant)
        sizes.removeValue(forKey: variant)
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

private struct ModelSelectionBackground: View {
    let selected: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ZStack(alignment: .leading) {
            OzenPalette.teal.opacity(contrast == .increased ? 0.16 : 0.08)
            Capsule()
                .fill(OzenPalette.teal)
                .frame(width: contrast == .increased ? 4 : 3)
                .padding(.vertical, 12)
                .padding(.leading, 6)
                .scaleEffect(x: 1, y: selected ? 1 : 0.2)
        }
        .opacity(selected ? 1 : 0)
        .animation(reduceMotion || !selected ? nil : .easeOut(duration: 0.2), value: selected)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .accessibilityHidden(true)
    }
}

struct ModelDownloadMeter: View {
    let fraction: Double
    let secondsRemaining: Double?

    private var percent: Int { Int((fraction * 100).rounded()) }

    private var progress: some View {
        Label {
            Text(tr("מורידים… %1%", "Downloading… %1%", args: ["\(percent)"]))
                .fontWeight(.semibold)
                .monospacedDigit()
        } icon: {
            Image(systemName: "arrow.down.circle.fill")
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(OzenPalette.sky)
                .accessibilityHidden(true)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let secondsRemaining, secondsRemaining.isFinite, secondsRemaining > 0, percent < 100 {
                let time = Text(PhasePresentation.remainingText(seconds: secondsRemaining))
                    .foregroundStyle(.secondary)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        progress.fixedSize()
                        Spacer(minLength: 0)
                        time.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        progress
                        time
                    }
                }
            } else {
                progress
            }
            ModelTransferBar(fraction: fraction)
        }
        .font(.subheadline)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct ModelTransferBar: View {
    let fraction: Double
    @State private var fill: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    init(fraction: Double) {
        self.fraction = fraction
        _fill = State(initialValue: fraction)
    }

    static func shouldAnimate(from old: Double, to new: Double, reduceMotion: Bool) -> Bool {
        !reduceMotion && new > old && new - old <= 0.01 + Double.ulpOfOne
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(contrast == .increased ? 0.24 : 0.12))
                Capsule()
                    .fill(OzenPalette.sky)
                    .frame(width: proxy.size.width * CGFloat(reduceMotion ? fraction : fill))
            }
        }
        .frame(height: contrast == .increased ? 8 : 6)
        .accessibilityHidden(true)
        .onChange(of: fraction) { old, new in
            let animate = Self.shouldAnimate(from: old, to: new, reduceMotion: reduceMotion)
            withAnimation(animate ? .easeOut(duration: 0.15) : nil) { fill = new }
        }
    }
}

struct ModelRatings: View {
    let option: WhisperModelOption
    let language: UILanguage

    var body: some View {
        let speed = RatingDots(label: tr("מהירות", "Speed"), value: option.speed)
        if language == .hebrew {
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
                            Circle().fill(OzenPalette.teal)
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
