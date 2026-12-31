public enum StarterModel {
    public static let variant = "base"

    private static let languages: Set<UILanguage> = [
        .english, .spanish, .portuguese, .german, .french, .russian, .chineseSimplified,
    ]

    public static func settingsFor(_ chosen: AppSettings) -> AppSettings? {
        guard chosen.engine == .whisperKit, languages.contains(chosen.spokenLanguage), chosen.whisperModelVariant != variant,
              PhoneModelLanguage.writes(variant, language: chosen.spokenLanguage),
              let starterSize = WhisperModelCatalog.option(for: variant)?.sizeMB
        else { return nil }
        if let chosenSize = WhisperModelCatalog.option(for: chosen.whisperModelVariant)?.sizeMB, chosenSize <= starterSize { return nil }
        var starter = chosen
        starter.whisperModelVariant = variant
        return starter
    }

    public static func resumeSettings(chosen: AppSettings, modelReady: Bool) -> (settings: AppSettings, keepsBuiltIn: Bool) {
        guard !modelReady, let starter = settingsFor(chosen) else { return BuiltInWhileWaiting.resumeSettings(chosen: chosen, modelReady: modelReady) }
        return (starter, true)
    }

    public static func wasOnlyCutOff(_ why: EngineUnavailability?) -> Bool {
        why?.connectionLost == true && (why?.kind == .modelDownloadFailed || why?.kind == .waitingForWiFi)
    }

    public static func waitsForConnection(_ why: EngineUnavailability?, canDownloadNow: Bool) -> Bool {
        why?.kind == .waitingForWiFi || (wasOnlyCutOff(why) && !canDownloadNow)
    }

    public static func chosenIsFurtherAlong(chosenLeftMegabytes: Int, starterLeftMegabytes: Int?) -> Bool {
        chosenLeftMegabytes > 0 && chosenLeftMegabytes <= (starterLeftMegabytes ?? 0)
    }
}
