public enum BackupModelStatus: Sendable, Equatable {
    case notNeeded
    case ready
    case heldAfterCrash
    case missing(megabytes: Int)
    case downloading(fraction: Double)
    case waitingForWiFi
    case retrying
    case offline
    case notEnoughRoom(megabytes: Int)
    case failed
}

public enum BackupModel {
    public static func status(
        engine: TranscriptionEngineKind,
        installed: Bool,
        sizeMegabytes: Int,
        downloading: Double?,
        failed: Bool,
        shortfallMegabytes: Int?,
        network: NetworkConditions?,
        allowCellular: Bool
    ) -> BackupModelStatus {
        guard engine == .homeServer || engine == .cloud else { return .notNeeded }
        if installed { return .ready }
        if let downloading { return .downloading(fraction: downloading) }
        if let shortfallMegabytes { return .notEnoughRoom(megabytes: shortfallMegabytes) }
        switch ModelDownloadGate.decide(network: network, allowCellular: allowCellular) {
        case .offline: return .offline
        case .waitForWiFi: return .waitingForWiFi
        case .proceed: return failed ? .failed : .missing(megabytes: sizeMegabytes)
        }
    }

    public static func shouldOffer(after unreachable: EngineUnavailability.Kind?, status: BackupModelStatus, spoken: UILanguage = .hebrew, variant: String = "", memoryBytes: Int64? = nil) -> Bool {
        let offered = variantToOffer(wanted: variant, language: spoken, memoryBytes: memoryBytes)?.variant ?? variant
        guard unreachable == .homeServerUnreachable, PhoneModelLanguage.writes(offered, language: spoken) else { return false }
        switch status {
        case .missing, .failed, .waitingForWiFi: return true
        default: return false
        }
    }

    public static func shouldOfferAfterPairing(status: BackupModelStatus) -> Bool {
        switch status {
        case .missing, .failed: return true
        default: return false
        }
    }

    public static func variantToOffer(wanted: String, language: UILanguage, memoryBytes: Int64?) -> WhisperModelOption? {
        if let option = WhisperModelCatalog.option(for: wanted), DeviceModelAdvisor.fitsMemory(option, memoryBytes: memoryBytes) {
            return option
        }
        let fallback = FileModelChoice.toDownload(for: language, on: nil, memoryBytes: memoryBytes)
        return DeviceModelAdvisor.fitsMemory(fallback, memoryBytes: memoryBytes) ? fallback : nil
    }

    public static func selectionForBackup(selected: String, language: UILanguage, memoryBytes: Int64?) -> String? {
        variantToOffer(wanted: selected, language: language, memoryBytes: memoryBytes)?.variant
    }

    public static func shouldOfferAfterPairing(
        status: BackupModelStatus,
        wantedVariant: String,
        language: UILanguage,
        memoryBytes: Int64?
    ) -> Bool {
        guard let offered = variantToOffer(wanted: wantedVariant, language: language, memoryBytes: memoryBytes),
              PhoneModelLanguage.writes(offered.variant, language: language)
        else { return false }
        return shouldOfferAfterPairing(status: status)
    }

    public static func sizeToOffer(status: BackupModelStatus, modelMegabytes: Int) -> Int? {
        switch status {
        case .missing(let megabytes): return megabytes
        case .failed: return modelMegabytes
        default: return nil
        }
    }

    /// `overCellular`: the person asked for this one download over cellular
    /// data, past a wait for Wi-Fi, without allowing every model download
    /// there.
    public static func canStart(_ status: BackupModelStatus, overCellular: Bool = false) -> Bool {
        switch status {
        case .missing, .failed: return true
        case .waitingForWiFi: return overCellular
        default: return false
        }
    }

    public static func announces(_ status: BackupModelStatus, after previous: BackupModelStatus) -> Bool {
        switch (status, previous) {
        case (.notNeeded, _), (.missing, _), (_, .notNeeded): return false
        case (.downloading, .downloading), (.notEnoughRoom, .notEnoughRoom): return false
        default: return status != previous
        }
    }
}
