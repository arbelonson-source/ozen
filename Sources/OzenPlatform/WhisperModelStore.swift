import CoreML
import Foundation
@preconcurrency import WhisperKit
import OzenKit

/// Where Whisper models live on the device and how they get there. Both
/// the engine (which needs a folder to load) and the model manager screen
/// (which shows what's installed, how big it is, and lets the user delete
/// it) go through here so they agree on paths.
///
/// Models are kept under Application Support and flagged as excluded from
/// backup: a 600 MB–3 GB model in Documents would otherwise be uploaded to
/// iCloud on every backup, which is both slow and pointless since it can
/// be re-downloaded.
public struct WhisperModelStore: Sendable {
    public static let repository = "argmaxinc/whisperkit-coreml"

    public let downloadBase: URL
    public let cellularPolicy: CellularDownloadPolicy

    public init(downloadBase: URL? = nil, cellularPolicy: CellularDownloadPolicy = .shared) {
        self.cellularPolicy = cellularPolicy
        if let downloadBase {
            self.downloadBase = downloadBase
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            self.downloadBase = support.appendingPathComponent("ozen-whisper-models", isDirectory: true)
        }
    }

    /// Where a load under way is noted, so a launch after iOS ended the
    /// app in the middle of one can tell (see `ModelLoadingMarker`).
    public var loadingMarker: ModelLoadingMarker { ModelLoadingMarker(folder: downloadBase) }

    /// Mirrors swift-transformers' HubApi layout, which `WhisperKit.download`
    /// uses underneath: `<base>/models/<repo>/<folder>`.
    public var modelsRoot: URL {
        downloadBase
            .appendingPathComponent("models", isDirectory: true)
            .appendingPathComponent(Self.repository, isDirectory: true)
    }

    public func folder(for variant: String) -> URL {
        modelsRoot.appendingPathComponent(WhisperModelCatalog.folderName(for: variant), isDirectory: true)
    }

    /// Where the hub keeps the file of `variant` it is still downloading.
    /// It sits under a hidden folder, so without this a cut-off download's
    /// partial file (often the 300-600 MB encoder weights) was left out of
    /// the sizes on the model screen and survived deleting the model.
    public func partialFolder(for variant: String) -> URL {
        ModelDiskSpace.partialFolder(modelsRoot: modelsRoot, folderName: WhisperModelCatalog.folderName(for: variant))
    }

    /// See `ModelFolderInspector` for what "complete" means and why the
    /// bundle directories alone don't prove it. A download cut off before
    /// its first file finished has no folder yet, only a partial file, and
    /// counts as interrupted so the model screen can offer to delete it.
    public func state(of variant: String) -> ModelFolderState {
        ModelDiskSpace.state(of: folder(for: variant), partialFolder: partialFolder(for: variant))
    }

    /// The folder for `variant` if a usable model is on disk. A cut-off
    /// download fails this and is simply downloaded again; the hub skips
    /// every file that already arrived, so only the rest is fetched.
    public func installedFolder(for variant: String) -> URL? {
        state(of: variant).isUsable ? folder(for: variant) : nil
    }

    /// Where the tokenizer is cached. It comes from a different hub repo
    /// than the model and is fetched on the first load, so this lives
    /// beside the models: excluded from backup, same base folder.
    public var tokenizerBase: URL { downloadBase }

    /// A first load can fail before it writes the ready marker. Check the
    /// selected family's two files directly, even on that first attempt.
    public func hasCachedTokenizer(for variant: String) -> Bool {
        BackupTokenizer(variant: variant, cache: downloadBase, model: folder(for: variant))?.hasCachedFiles() == true
    }

    /// Whether any Whisper tokenizer has been cached yet.
    ///
    /// A tokenizer fetch interrupted mid-write (a dropped connection, the
    /// app backgrounded) leaves the file present but unparsable. Reporting
    /// that as "cached" would misclassify every future load failure as a
    /// broken model instead of an incomplete download, and the corrupt file
    /// would sit there forever since nothing else ever checks its content;
    /// this removes it so the next attempt gets a real fetch instead.
    public func hasCachedTokenizer() -> Bool {
        let openai = downloadBase
            .appendingPathComponent("models", isDirectory: true)
            .appendingPathComponent("openai", isDirectory: true)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: openai.path) else { return false }
        var foundValid = false
        for name in names {
            let path = openai.appendingPathComponent(name).appendingPathComponent("tokenizer.json")
            if BackupTokenizer.hasCachedJSON(at: path) { foundValid = true }
        }
        return foundValid
    }

    public func markComplete(variant: String) {
        try? ModelFolderInspector.markComplete(folder(for: variant))
    }

    /// Whether this phone has loaded `variant` since iOS was last updated.
    /// The first load compiles the model for the chip and takes minutes,
    /// and iOS throws that work away with a system update: the next load
    /// takes minutes again, and the screen said "Just a moment" all the
    /// while. A marker beside the model (gone with it when it is deleted)
    /// holds the iOS version it was loaded on (see `ModelLoadMarker`).
    public func hasLoadedBefore(variant: String) -> Bool {
        ModelLoadMarker.hasLoadedBefore(folder(for: variant), system: ProcessInfo.processInfo.operatingSystemVersionString)
    }

    public func markLoaded(variant: String) {
        ModelLoadMarker.markLoaded(folder(for: variant), system: ProcessInfo.processInfo.operatingSystemVersionString)
        DamagedModelCheck.clearRepairedMarker(repairedMarker(for: variant))
    }

    /// After a model with a completion marker failed to load: compares its
    /// files with what was published (sizes, then checksums, off the main
    /// actor) and removes it if any differ, so the normal download fetches
    /// it again. False when the files match, or when there is nothing to
    /// compare against (offline for a hub model): the failure then stays
    /// what it was.
    public func removeIfDamaged(variant: String, allowCellular: Bool) async -> Bool {
        let folder = folder(for: variant)
        let partial = partialFolder(for: variant)
        let marker = repairedMarker(for: variant)
        let memo = checkedMemo(for: variant)
        guard let expected = await expectedFiles(variant: variant, folder: folder, allowCellular: allowCellular) else { return false }
        return await Task.detached(priority: .utility) {
            let fetcher = URLSessionReleaseFileFetcher()
            return DamagedModelCheck.removeIfDamaged(folder: folder, partialFolder: partial, expected: expected, repairedMarker: marker, checkedMemo: memo, sha256: fetcher.sha256(of:))
        }.value
    }

    /// Kept outside the model folder, which is what gets removed.
    private func repairedMarker(for variant: String) -> URL {
        modelsRoot.appendingPathComponent(WhisperModelCatalog.folderName(for: variant) + ".damaged-removed")
    }

    /// Beside the model folder, so it is outside what gets removed.
    private func checkedMemo(for variant: String) -> URL {
        modelsRoot.appendingPathComponent(WhisperModelCatalog.folderName(for: variant) + ".checked-good")
    }

    private func expectedFiles(variant: String, folder: URL, allowCellular: Bool) async -> [ExpectedModelFile]? {
        switch WhisperModelCatalog.option(for: variant)?.source ?? .whisperKitHub {
        case .ozenRelease:
            let data = try? Data(contentsOf: folder.appendingPathComponent(ReleaseModelManifest.assetName))
            let listed = data.flatMap { try? ReleaseModelManifest.parse($0) }.map(DamagedModelCheck.expected(from:)) ?? []
            let all = CompiledModelSums.merged(listed, in: folder)
            return all.isEmpty ? nil : all
        case .whisperKitHub:
            let name = WhisperModelCatalog.folderName(for: variant)
            guard let url = URL(string: "https://huggingface.co/api/models/\(Self.repository)/tree/main/\(name)?recursive=true") else { return nil }
            var request = URLRequest(url: url, timeoutInterval: 20)
            // Mobile data only when the person allows it for the model
            // download itself; the listing is a few kilobytes.
            request.allowsExpensiveNetworkAccess = allowCellular
            request.allowsConstrainedNetworkAccess = allowCellular
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200
            else { return nil }
            return DamagedModelCheck.expected(fromHubListing: data, folderName: name, presentIn: folder)
        }
    }

    public func isInstalled(_ variant: String) -> Bool {
        installedFolder(for: variant) != nil
    }

    public func isBackupReady(_ variant: String) -> Bool {
        guard isInstalled(variant) else { return false }
        return BackupTokenizer(variant: variant, cache: downloadBase, model: folder(for: variant))?.ready == true
    }

    /// Prepare the same tokenizer the engine will use on its first offline
    /// start. Loading the entire model here would compete with live captions.
    public func prepareBackup(
        variant: String, allowCellular: Bool, since mark: Int? = nil,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let mark = mark ?? cellularPolicy.mark
        guard let tokenizer = BackupTokenizer(variant: variant, cache: downloadBase, model: folder(for: variant)) else {
            throw CocoaError(.fileReadUnknown)
        }
        if !isInstalled(variant) {
            _ = try await download(variant: variant, allowCellular: allowCellular, since: mark) { progress($0 * 0.99) }
        }
        try Task.checkCancellation()
        if !tokenizer.ready {
            try await GuardedDownload.run(
                allowCellular: allowCellular, policy: cellularPolicy, since: mark,
                network: { PathConditionStream.make() }
            ) { [self] in
                guard let family = ModelVariant.allCases.first(where: { $0.description == tokenizer.family }) else {
                    throw CocoaError(.fileReadUnknown)
                }
                _ = try await ModelUtilities.loadTokenizer(for: family, tokenizerFolder: tokenizerBase)
                try Task.checkCancellation()
                try tokenizer.markPrepared()
            }
        }
        guard isBackupReady(variant) else { throw CocoaError(.fileReadCorruptFile) }
        progress(1)
    }

    public func installedVariants() -> [String] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: modelsRoot.path) else { return [] }
        return names
            .compactMap(WhisperModelCatalog.variant(fromFolderName:))
            .filter { isInstalled($0) }
            .sorted()
    }

    public func sizeOnDisk(of variant: String) -> Int64 {
        ModelDiskSpace.size(of: folder(for: variant), partialFolder: partialFolder(for: variant))
    }

    public func totalSizeOnDisk() -> Int64 {
        ModelDiskSpace.bytes(in: modelsRoot)
    }

    /// Deletes a model's files, first stopping a download still writing
    /// them. A download goes on after the captions that started it stop,
    /// so starting them again can join it; deleted under it, the model's
    /// folder came back with the files it fetched next.
    public func delete(variant: String) async throws {
        await cancelDownload(variant: variant)
        try ModelDiskSpace.delete(folder(for: variant), partialFolder: partialFolder(for: variant))
        DamagedModelCheck.clearRepairedMarker(repairedMarker(for: variant))
    }

    /// Stops a download of `variant` still running, if any, and returns
    /// once it has ended. What it fetched stays for a later resume.
    public func cancelDownload(variant: String) async {
        await DownloadCoordinator.shared.cancel(for: folder(for: variant))
    }

    /// Leaves a download of `variant` for `owner`, an engine that asked for
    /// it: it goes on while anyone else, Settings say, still wants it.
    public func withdrawDownload(variant: String, owner: some Hashable & Sendable) async {
        await DownloadCoordinator.shared.withdraw(for: folder(for: variant), owner: owner)
    }

    /// How far a download of `variant` running anywhere in the app has got,
    /// or nil when none is.
    public func downloadProgress(variant: String) async -> Double? {
        await DownloadCoordinator.shared.progress(for: folder(for: variant))
    }

    /// Whether a download of `variant` has fetched its last byte and is now
    /// checking the files.
    public func isChecking(variant: String) async -> Bool {
        await DownloadCoordinator.shared.isChecking(for: folder(for: variant))
    }

    /// Downloads (or resumes) a model, reporting 0…1 progress, and returns
    /// the folder to load from. Routed through `DownloadCoordinator` so two
    /// calls for the same variant, from two different `WhisperModelStore`
    /// values, never write the same folder at once: a dropped engine's
    /// download still running when captions start again is joined, not
    /// raced, and the second caller hears its progress too.
    ///
    /// `since` is the `cellularPolicy` mark from when `allowCellular` was
    /// decided: mobile data turned off after that takes the permission back.
    ///
    /// Without `allowCellular`, Wi-Fi dropping part-way stops the download
    /// instead of moving it onto the phone plan. A watch on the connection
    /// cancels it (`GuardedDownload`): this throws `CellularDownloadStopped`
    /// and what arrived is kept for the next try. A model from the app's own
    /// releases also asks for every file with cellular data and Low Data
    /// Mode refused, which covers the time she is away from the app: its
    /// download runs on in the background, where such a request waits for
    /// Wi-Fi instead of failing. Not caught: iOS Wi-Fi Assist, which keeps
    /// reporting Wi-Fi, and the short moment between the phone switching to
    /// cellular data and the system saying so.
    public func download(
        variant: String,
        allowCellular: Bool = true,
        since mark: Int? = nil,
        owner: (any Hashable & Sendable)? = nil,
        checking: @escaping @Sendable () -> Void = {},
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let mark = mark ?? cellularPolicy.mark
        let permitted: @Sendable () -> Bool = { [cellularPolicy] in
            allowCellular && !cellularPolicy.isRevoked(since: mark)
        }
        return try await DownloadCoordinator.shared.run(
            for: folder(for: variant), owner: owner, permitted: permitted, progress: progress, checking: checking
        ) { [self] report, reportChecking in
            try await performDownload(variant: variant, allowCellular: allowCellular, since: mark, checking: reportChecking, progress: report)
        }
    }

    private func performDownload(
        variant: String,
        allowCellular: Bool,
        since mark: Int,
        checking: @escaping @Sendable () -> Void,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        try prepareDownloadBase()
        let folder: URL
        switch WhisperModelCatalog.option(for: variant)?.source ?? .whisperKitHub {
        case .whisperKitHub:
            // The hub counts every file of a model as an equal share, its
            // 243-byte ones and the weights holding 59-79% of the bytes
            // alike: the bar raced through the small files and crawled
            // through the big one, and the time left said "about 45
            // minutes" for a five-minute download, then "less than a
            // minute" with three to go. The bytes on disk are shown instead.
            let meter = HubDownloadMeter(modelsRoot: modelsRoot, variant: variant)
            folder = try await GuardedDownload.run(
                allowCellular: allowCellular,
                policy: cellularPolicy,
                since: mark,
                network: { PathConditionStream.make() }
            ) {
                try await WhisperKit.download(
                    variant: variant,
                    downloadBase: downloadBase,
                    useBackgroundSession: false,
                    from: Self.repository,
                    progressCallback: { downloadProgress in
                        let reported = downloadProgress.fractionCompleted
                        progress(meter?.fraction(reported: reported) ?? reported)
                    }
                )
            }
        case .ozenRelease(let tag):
            let release = self.folder(for: variant)
            folder = release
            // Compiling at the end takes a moment of its own, so the
            // download's share of the bar stops just short of full.
            _ = try await GuardedDownload.run(
                allowCellular: allowCellular,
                policy: cellularPolicy,
                since: mark,
                network: { PathConditionStream.make() }
            ) {
                let fetcher = URLSessionReleaseFileFetcher(allowCellular: allowCellular, policy: cellularPolicy, since: mark)
                return try await ReleaseModelDownloader(fetcher: fetcher)
                    .download(tag: tag, into: release, checking: checking) { progress($0 * 0.95) }
            }
            // The compile moves the bar on, one package at a time, rather
            // than leaving it on 95% for minutes like a stuck download.
            try await Self.compilePackages(in: folder) { progress(0.95 + $0 * 0.05) }
            progress(1)
        }
        // Only reached when every file arrived: this is the one moment the
        // folder is known to be whole. Not if the person cancelled, though:
        // WhisperKit 1.1.0 handed back the half-fetched folder when it was
        // cancelled, and the marker would have vouched for it.
        try DownloadFinish.finish(folder)
        return folder
    }

    /// Turns each Core ML package a release download left into the
    /// compiled bundle WhisperKit loads, and removes the package. Models
    /// from WhisperKit's hub arrive compiled already; a release built on a
    /// machine without Apple's compiler can't.
    ///
    /// Once the packages are gone, a checksum list of the compiled bundles
    /// is saved beside them (see `CompiledModelSums`), so damaged weights
    /// can be told from other load failures later.
    ///
    /// The packages are removed only once every one has compiled: removed
    /// one by one, a compile failing on the second (low memory on an older
    /// phone) left the first missing, and the next try downloaded it again.
    static func compilePackages(in folder: URL, progress: (Double) -> Void = { _ in }) async throws {
        let fileManager = FileManager.default
        let packages = try fileManager.contentsOfDirectory(atPath: folder.path)
            .filter { $0.hasSuffix(".mlpackage") }
            .sorted()
        for (done, name) in packages.enumerated() {
            let package = folder.appendingPathComponent(name, isDirectory: true)
            let compiled = try await MLModel.compileModel(at: package)
            let target = folder.appendingPathComponent(String(name.dropLast(".mlpackage".count)) + ".mlmodelc", isDirectory: true)
            try? fileManager.removeItem(at: target)
            try fileManager.moveItem(at: compiled, to: target)
            progress(Double(done + 1) / Double(packages.count))
        }
        for name in packages {
            try fileManager.removeItem(at: folder.appendingPathComponent(name, isDirectory: true))
        }
        if !packages.isEmpty {
            try? CompiledModelSums.record(in: folder, sha256: URLSessionReleaseFileFetcher().sha256(of:))
        }
    }

    private func prepareDownloadBase() throws {
        try FileManager.default.createDirectory(at: downloadBase, withIntermediateDirectories: true)
        var base = downloadBase
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try base.setResourceValues(values)
    }
}
