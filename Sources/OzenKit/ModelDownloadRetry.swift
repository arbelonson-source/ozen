extension FailedModelDownloads {
    public enum RowAction: Equatable, Sendable {
        case choose, confirmSwitch, retryDownload
    }

    public func rowAction(_ variant: String, installed: Bool, selected: Bool, listening: Bool) -> RowAction {
        if !installed && hasFailed(variant) { return .retryDownload }
        if !installed && !selected && listening { return .confirmSwitch }
        return .choose
    }

    public func showsRetry(_ variant: String, disabled: Bool) -> Bool {
        !disabled && hasFailed(variant)
    }
}
