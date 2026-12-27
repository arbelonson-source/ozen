public enum CloudCover {
    public static func phoneSettings(replacing settings: AppSettings, after failure: PipelineFailure) -> AppSettings? {
        guard settings.engine == .cloud || settings.engine == .homeServer,
              PhoneModelLanguage.anyModelWrites(settings.spokenLanguage),
              let kind = failure.engineUnavailability?.kind
        else { return nil }
        switch kind {
        case .cloudKeyNeeded, .cloudOutOfCredit, .cloudLanguageNotCovered, .noInternet, .homeServerUnreachable, .homeServerRejected:
            var onPhone = settings
            onPhone.engine = .whisperKit
            return onPhone
        default:
            return nil
        }
    }
}
