extension FailedModelDownloads {
    public enum RowAction: Equatable, Sendable {
        case choose, confirmSwitch, retryDownload
    }

    public func rowAction(
        _ variant: String, installed: Bool, selected: Bool, listening: Bool, explicitSwitch: Bool = false
    ) -> RowAction {
        if !explicitSwitch && !installed && hasFailed(variant) { return .retryDownload }
        if !installed && !selected && listening { return .confirmSwitch }
        return .choose
    }

    public enum RowStorage: Equatable, Sendable {
        case available, warn, block
    }

    public func rowStorage(
        _ option: WhisperModelOption, installed: Bool, selected: Bool, partial: Bool,
        onDiskBytes: Int64, availableBytes: Int64?
    ) -> RowStorage {
        let failed = hasFailed(option.variant)
        guard !installed, !partial || failed else { return .available }
        guard StorageSpaceGate.shortfallMegabytes(
            downloadMegabytes: option.remainingInstallMegabytes(onDiskBytes: onDiskBytes),
            availableBytes: availableBytes
        ) != nil else { return .available }
        return selected && !failed ? .warn : .block
    }

    public func showsRetry(_ variant: String, disabled: Bool) -> Bool {
        !disabled && hasFailed(variant)
    }
}
