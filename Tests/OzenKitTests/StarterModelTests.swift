import Testing
@testable import OzenKit

@Suite("Which model starts the captions while the chosen one downloads")
struct StarterModelTests {
    private func chosen(_ language: UILanguage, variant: String = "large-v3-v20240930_626MB") -> AppSettings {
        var settings = AppSettings.default
        settings.engine = .whisperKit
        settings.spokenLanguage = language
        settings.whisperModelVariant = variant
        settings.allowCellularModelDownload = true
        return settings
    }

    @Test("the languages Base writes well get the Base starter, everything else about the settings kept", arguments: [
        UILanguage.english, .spanish, .portuguese, .german, .french, .russian, .chineseSimplified,
    ])
    func languagesBaseWrites(language: UILanguage) throws {
        let settings = chosen(language)
        let starter = try #require(StarterModel.settingsFor(settings), "no starter for \(language)")
        #expect(starter.whisperModelVariant == "base")
        #expect(starter.engine == .whisperKit)
        #expect(starter.languageCode == settings.languageCode)
        #expect(starter.allowCellularModelDownload)
    }

    @Test("a language Base writes badly or not at all keeps the download first", arguments: [
        UILanguage.hebrew, .arabic, .hindi, .amharic, .ukrainian,
    ])
    func languagesBaseDoesNot(language: UILanguage) {
        #expect(StarterModel.settingsFor(chosen(language)) == nil)
    }

    @Test("Base itself, a model smaller than Base, and engines that load nothing here need no starter")
    func noStarterNeeded() {
        #expect(StarterModel.settingsFor(chosen(.english, variant: "base")) == nil)
        #expect(StarterModel.settingsFor(chosen(.english, variant: "tiny")) == nil)
        var cloud = chosen(.english)
        cloud.engine = .cloud
        #expect(StarterModel.settingsFor(cloud) == nil)
    }

    @Test("a resume while the chosen model is not ready goes on with the starter, once it is ready with the model")
    func resume() {
        let settings = chosen(.english)
        let notReady = StarterModel.resumeSettings(chosen: settings, modelReady: false)
        #expect(notReady.settings.whisperModelVariant == "base" && notReady.keepsBuiltIn)
        let ready = StarterModel.resumeSettings(chosen: settings, modelReady: true)
        #expect(ready.settings == settings && !ready.keepsBuiltIn)
        let hebrew = chosen(.hebrew)
        let plain = StarterModel.resumeSettings(chosen: hebrew, modelReady: false)
        #expect(plain.settings.engine == .appleSpeech && plain.keepsBuiltIn)
    }
}
