extension AppSettings {
    public func statusDestination(_ kind: TranscriptionEngineKind, appleLocal: Bool) -> String? {
        switch kind {
        case .whisperKit: return nil
        case .appleSpeech:
            guard allowServerFallbackForAppleSpeech && !appleLocal else { return nil }
            return tr("הקול עשוי לעבור לאפל", "Voice may go to Apple")
        case .cloud, .homeServer: return voiceDestination(kind)
        }
    }

    public func voiceDestination(
        _ kind: TranscriptionEngineKind, appleLocal: @autoclosure () -> Bool = false,
        in language: UILanguage = Localization.language
    ) -> String {
        switch kind {
        case .whisperKit:
            return tr("הקול נשאר בטלפון הזה", "Voice stays on this phone", in: language)
        case .homeServer:
            return tr("הקול עובר למחשב שלכם", "Voice goes to your computer", in: language)
        case .cloud:
            return cloudProvider.voiceDestination(in: language)
        case .appleSpeech:
            if appleLocal() {
                return allowServerFallbackForAppleSpeech
                    ? tr("שרתי אפל מופעלים · בשפה הזו הקול נשאר בטלפון", "Apple servers on · Voice stays on this phone for this language", in: language)
                    : tr("שרתי אפל כבויים · הקול נשאר בטלפון", "Apple servers off · Voice stays on this phone", in: language)
            }
            return allowServerFallbackForAppleSpeech
                ? tr("שרתי אפל מופעלים · הקול עשוי לעבור לאפל", "Apple servers on · Voice may go to Apple", in: language)
                : tr("שרתי אפל כבויים · השפה לא זמינה בטלפון", "Apple servers off · language unavailable on this phone", in: language)
        }
    }
}

extension CloudProvider {
    public func voiceDestination(in language: UILanguage = Localization.language) -> String {
        return tr("הקול עובר ל־%1", "Voice goes to %1", args: ["\(name)"], in: language)
    }
}
