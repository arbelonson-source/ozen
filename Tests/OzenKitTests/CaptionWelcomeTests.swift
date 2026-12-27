import Testing
@testable import OzenKit

struct CaptionWelcomeTests {
    private func welcome(_ phase: PipelinePhase, interrupted: Bool = false, speech: Bool = false, recording: Bool = false, soundsOnly: Bool = false) -> CaptionWelcome {
        CaptionWelcome(phase: phase, interrupted: interrupted, heldForSpeech: speech, heldForRecording: recording, soundsOnly: soundsOnly)
    }

    @Test func modelPreparationIsSeparateFromPermissionsAndNetworkChecks() {
        for stage in EnginePreparationProgress.Stage.allCases {
            let phase = PipelinePhase.preparingEngine(.init(stage: stage))
            let expected: CaptionWelcome = stage == .checkingSupport || stage == .requestingPermission ? .other : .preparing
            #expect(welcome(phase) == expected)
            #expect(!welcome(phase).allowsNameOffer)
            #expect(welcome(phase, interrupted: true) == .other)
        }
        #expect(!welcome(.startingAudio).allowsNameOffer)
        #expect(!welcome(.requestingMicrophonePermission).allowsNameOffer)
    }

    @Test func onlyShowListeningAndPauseWhenTheyAreTrue() {
        #expect(welcome(.listening) == .listening)
        #expect(welcome(.listening).allowsNameOffer)
        #expect(welcome(.idle).allowsNameOffer)
        #expect(welcome(.paused) == .paused)
        #expect(welcome(.paused).hint == nil)
        #expect(!welcome(.paused).allowsNameOffer)
        #expect(welcome(.listening, interrupted: true) == .other)
        #expect(welcome(.paused, speech: true) == .other)
        #expect(welcome(.paused, recording: true) == .other)
        #expect(welcome(.paused, soundsOnly: true) == .other)
    }
}
