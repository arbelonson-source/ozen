import Testing
@testable import OzenKit

struct FirstRunNoteTests {
    @Test("only Apple's recognition warns about iOS asking for speech permission; a paired home computer says so instead")
    func notes() {
        #expect(TranscriptionEngineKind.whisperKit.firstRunNote == .modelDownload)
        #expect(TranscriptionEngineKind.appleSpeech.firstRunNote == .speechPermission)
        #expect(TranscriptionEngineKind.homeServer.firstRunNote == .homeComputer)
        #expect(TranscriptionEngineKind.cloud.firstRunNote == .none)
    }
}

struct AudioLeavesPhoneTests {
    @Test("the first page's 'nothing is sent to the internet' holds only when the audio stays on the phone")
    func leaves() {
        var settings = AppSettings.default
        settings.engine = .whisperKit
        #expect(!settings.audioLeavesPhone)
        settings.engine = .appleSpeech
        settings.allowServerFallbackForAppleSpeech = false
        #expect(!settings.audioLeavesPhone)
        settings.allowServerFallbackForAppleSpeech = true
        #expect(settings.audioLeavesPhone)
        settings.engine = .homeServer
        #expect(settings.audioLeavesPhone)
        settings.engine = .cloud
        #expect(settings.audioLeavesPhone)
    }
}

struct OnboardingSummaryTests {
    @Test func checkingTheSelectedModelDoesNotAnnounceAResultEarly() {
        let checking = OnboardingSummary(microphone: true, note: .modelDownload, modelInstalled: nil)
        #expect(checking.heading == .pending)
        #expect(!checking.needsDownload)
        let denied = OnboardingSummary(microphone: false, note: .modelDownload, modelInstalled: nil)
        #expect(denied.heading == .microphoneDenied)
        let remote = OnboardingSummary(microphone: true, note: .homeComputer, modelInstalled: nil)
        #expect(remote.heading == .ready)
    }

    @Test func aMissingMicrophoneNeverLooksReady() {
        for installed in [true, false] {
            let denied = OnboardingSummary(microphone: false, note: .modelDownload, modelInstalled: installed)
            #expect(denied.heading == .microphoneDenied)
            #expect(denied.needsDownload == !installed)
            let unasked = OnboardingSummary(microphone: nil, note: .modelDownload, modelInstalled: installed)
            #expect(unasked.heading == .pending)
        }
    }

    @Test func returningToSetupDoesNotPromiseAnUnnecessaryDownload() {
        let installed = OnboardingSummary(microphone: true, note: .modelDownload, modelInstalled: true)
        #expect(!installed.needsDownload)
        #expect(installed.heading == .ready)
        let missing = OnboardingSummary(microphone: true, note: .modelDownload, modelInstalled: false)
        #expect(missing.needsDownload)
        #expect(missing.heading == .pending)
        for note in [FirstRunNote.speechPermission, .homeComputer, .none] {
            let remote = OnboardingSummary(microphone: true, note: note, modelInstalled: false)
            #expect(!remote.needsDownload)
            #expect(remote.heading == (note == .speechPermission ? .pending : .ready))
        }
    }
}
