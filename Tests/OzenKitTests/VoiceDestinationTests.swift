import Testing
@testable import OzenKit

struct VoiceDestinationTests {
    @Test func statusOnlyForRemoteSpeech() {
        var settings = AppSettings.default
        #expect(settings.statusDestination(.whisperKit, appleLocal: false) == nil)
        settings.allowServerFallbackForAppleSpeech = true
        #expect(settings.statusDestination(.appleSpeech, appleLocal: true) == nil)
        #expect(settings.statusDestination(.appleSpeech, appleLocal: false) != nil)
        settings.allowServerFallbackForAppleSpeech = false
        #expect(settings.statusDestination(.appleSpeech, appleLocal: false) == nil)
    }

    @Test func applePermissionAndLanguage() {
        var settings = AppSettings.default
        for allowed in [false, true] {
            settings.allowServerFallbackForAppleSpeech = allowed
            for supported in [false, true] {
                let line = settings.voiceDestination(.appleSpeech, appleLocal: supported, in: .english)
                #expect(line.contains(allowed ? "on ·" : "off ·"))
                if supported { #expect(line.contains("this phone")) }
                else { #expect(line.contains(allowed ? "may go to Apple" : "language unavailable")) }
                #expect(settings.voiceDestination(.whisperKit, in: .english) == "Voice stays on this phone")
                #expect(settings.voiceDestination(.homeServer, in: .english) == "Voice goes to your computer")
            }
        }
        for service in CloudProvider.allCases {
            settings.cloudProvider = service
            #expect(settings.voiceDestination(.cloud, in: .english).contains(service.name))
        }
    }
}
