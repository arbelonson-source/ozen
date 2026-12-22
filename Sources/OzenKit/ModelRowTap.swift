import Foundation

public enum ModelRowTap: Equatable, Sendable {
    case retryCaptions
    case startCaptions
    case downloadModel
    case nothing

    public static func onSelectedModel(failure: EngineUnavailability.Kind?, captionsIdle: Bool, installed: Bool) -> ModelRowTap {
        if let failure, failure == .modelDownloadFailed || failure == .waitingForWiFi { return .retryCaptions }
        if captionsIdle { return .startCaptions }
        return installed ? .nothing : .downloadModel
    }
}
