import Testing
@testable import OzenKit

@Suite("What the Say screen says when replies go to a headset instead of the phone")
struct SpeakingRouteTests {
    private func output(_ kind: SpeakingOutput.Kind, _ name: String = "") -> SpeakingOutput {
        SpeakingOutput(kind: kind, name: name)
    }

    @Test("the phone's own speaker, or an earpiece, or no output at all, says nothing")
    func ownSpeakerSaysNothing() {
        Localization.$override.withValue(.english) {
            #expect(SpeakingRoute.notice(outputs: [output(.phoneSpeaker, "Speaker")]) == nil)
            #expect(SpeakingRoute.notice(outputs: [output(.earpiece, "Receiver")]) == nil)
            #expect(SpeakingRoute.notice(outputs: []) == nil)
        }
    }

    @Test("a headset, hearing aid, wired, car or other device is named in the notice")
    func externalDeviceIsNamed() {
        Localization.$override.withValue(.english) {
            for kind: SpeakingOutput.Kind in [.bluetooth, .hearingAid, .wired, .car, .other] {
                #expect(SpeakingRoute.notice(outputs: [output(kind, "Sam’s buds")]) == "Replies are playing through Sam’s buds, so the other person may not hear them.")
            }
        }
    }

    @Test("with no name from the system, the notice says headphones")
    func unnamedSaysHeadphones() {
        Localization.$override.withValue(.english) {
            #expect(SpeakingRoute.notice(outputs: [output(.bluetooth, "  ")]) == "Replies are playing through headphones, so the other person may not hear them.")
            #expect(SpeakingRoute.notice(outputs: [output(.wired)]) == "Replies are playing through headphones, so the other person may not hear them.")
        }
    }

    @Test("when the phone's speaker is playing too, nobody is shut out and nothing is said")
    func speakerAmongOthersSaysNothing() {
        Localization.$override.withValue(.english) {
            #expect(SpeakingRoute.notice(outputs: [output(.bluetooth, "Buds"), output(.phoneSpeaker)]) == nil)
        }
    }

    @Test("the button says it uses the phone's speaker")
    func buttonText() {
        Localization.$override.withValue(.english) {
            #expect(SpeakingRoute.speakerButton == "Use the phone’s speaker")
        }
    }
}

@Suite("What a screen reader hears about the speaker choice")
struct SpeakingRouteScreenReaderTests {
    @Test("the pending button names the next reply and tells VoiceOver how to cancel")
    func pendingSpeakerChoice() {
        Localization.$override.withValue(.english) {
            let idle = SpeakingRoute.speakerControl(pending: false)
            #expect(idle.label == "Use the phone’s speaker")
            #expect(idle.hint.isEmpty)
            let pending = SpeakingRoute.speakerControl(pending: true)
            #expect(pending.label == "Phone speaker requested for the next spoken reply")
            #expect(pending.hint == "Double-tap again to cancel this choice.")
            #expect(pending.label != SpeakingRoute.speakerChosenAnnouncement)
        }
    }

    @Test("the pending label and cancellation hint are translated", arguments: UILanguage.allCases)
    func pendingSpeakerTranslation(_ language: UILanguage) {
        Localization.$override.withValue(language) {
            let pending = SpeakingRoute.speakerControl(pending: true)
            #expect(!pending.label.isEmpty)
            #expect(!pending.hint.isEmpty)
            #expect(pending.label != SpeakingRoute.speakerButton)
            #expect(pending.label != SpeakingRoute.speakerChosenAnnouncement)
            if language != .english {
                #expect(pending.label != "Phone speaker requested for the next spoken reply")
                #expect(pending.hint != "Double-tap again to cancel this choice.")
            }
        }
    }

    @Test("choosing the phone's speaker is announced")
    func chosenAnnouncement() {
        Localization.$override.withValue(.english) {
            #expect(SpeakingRoute.speakerChosenAnnouncement == "Replies will play on the phone’s speaker")
        }
    }

    @Test("where the speaker cannot be chosen, the notice says how to fix it")
    func cannotChooseHint() {
        Localization.$override.withValue(.english) {
            #expect(SpeakingRoute.cannotChooseHint == "To fix this, disconnect the headset or hearing aid.")
        }
    }
}

@Suite("Routing spoken replies without changing the microphone between replies")
@MainActor
struct ReplySpeakerOverrideTests {
    @Test func theButtonWaitsForSpeechAndOnlyTheOwnedOverrideIsCleared() {
        var ports: [ReplySpeakerOverride.Port] = []
        var announcements = 0
        let route = ReplySpeakerOverride { ports.append($0); return true }
        route.begin(generation: 1)
        route.end(generation: 1)
        route.choose(outputs: ["wired"]) { announcements += 1 }
        #expect(ports.isEmpty)
        #expect(announcements == 0)
        #expect(route.pending)
        route.begin(generation: 2)
        #expect(!route.pending)
        #expect(ports == [.speaker])
        #expect(announcements == 1)
        route.end(generation: 2)
        route.end(generation: 2)
        #expect(ports == [.speaker, .system])
        #expect(route.requested)
        route.begin(generation: 3)
        route.end(generation: 3)
        #expect(ports == [.speaker, .system, .speaker, .system])
        #expect(announcements == 1)
    }

    @Test func aPendingChoiceCanBeUndoneBeforePlay() {
        let route = ReplySpeakerOverride { _ in Issue.record("The choice was undone"); return false }
        route.choose(outputs: ["wired"]) { Issue.record("No announcement before Play") }
        #expect(route.pending)
        route.cancelPendingChoice()
        route.begin(generation: 1)
        route.end(generation: 1)
        #expect(!route.requested)
        #expect(!route.pending)
    }

    @Test func stoppingTheOldReplyCannotChangeTheReplacement() {
        var ports: [ReplySpeakerOverride.Port] = []
        let route = ReplySpeakerOverride { ports.append($0); return true }
        route.begin(generation: 1)
        route.choose(outputs: ["wired"]) {}
        route.begin(generation: 2)
        route.end(generation: 1)
        route.restoreIfIdle()
        #expect(ports == [.speaker])
        #expect(route.isOverriding)
        route.end(generation: 2)
        #expect(ports == [.speaker, .system])
        #expect(!route.isOverriding)
    }

    @Test func aDeviceChangeRevokesPendingAndActiveRequests() {
        var ports: [ReplySpeakerOverride.Port] = []
        let route = ReplySpeakerOverride { ports.append($0); return true }
        route.choose(outputs: ["wired"]) { Issue.record("The device changed before speech") }
        route.routeChanged(devicesChanged: true, outputs: ["other"], onSpeaker: false)
        route.begin(generation: 1)
        #expect(ports.isEmpty)
        route.choose(outputs: ["wired"]) {}
        route.routeChanged(devicesChanged: true, outputs: ["phone"], onSpeaker: true)
        route.end(generation: 1)
        route.begin(generation: 2)
        route.end(generation: 2)
        #expect(ports == [.speaker, .system])
        #expect(!route.requested)
    }

    @Test func returningToTheSameHeadphonesDoesNotRestoreAnIdleSpeakerRequest() {
        var ports: [ReplySpeakerOverride.Port] = []
        let route = ReplySpeakerOverride { ports.append($0); return true }
        route.choose(outputs: ["wired"]) { Issue.record("Output was changed before Play") }
        route.routeChanged(devicesChanged: false, outputs: ["phone"], onSpeaker: true)
        route.routeChanged(devicesChanged: false, outputs: ["wired"], onSpeaker: false)
        route.begin(generation: 1)
        route.end(generation: 1)
        #expect(!route.requested)
        #expect(ports.isEmpty)
    }

    @Test func aDifferentOutputBetweenRepliesCancelsTheSpeakerChoice() {
        var ports: [ReplySpeakerOverride.Port] = []
        let route = ReplySpeakerOverride { ports.append($0); return true }
        route.choose(outputs: ["wired"]) {}
        route.begin(generation: 1)
        route.end(generation: 1)
        route.routeChanged(devicesChanged: false, outputs: ["wired"], onSpeaker: false)
        #expect(route.requested)
        route.routeChanged(devicesChanged: false, outputs: ["hearing"], onSpeaker: false)
        route.begin(generation: 2)
        route.end(generation: 2)
        #expect(!route.requested)
        #expect(ports == [.speaker, .system])
    }

    @Test func aNewOutputChosenDuringSpeechIsLeftAlone() {
        var ports: [ReplySpeakerOverride.Port] = []
        let route = ReplySpeakerOverride { ports.append($0); return true }
        route.choose(outputs: ["wired"]) {}
        route.begin(generation: 1)
        route.routeChanged(devicesChanged: false, outputs: ["phone"], onSpeaker: true)
        #expect(route.isOverriding)
        route.routeChanged(devicesChanged: false, outputs: ["other"], onSpeaker: false)
        route.end(generation: 1)
        route.begin(generation: 2)
        route.end(generation: 2)
        #expect(ports == [.speaker])
        #expect(!route.requested)
    }

    @Test func aRefusedOverrideNeverAnnouncesSuccessOrClearsAnotherRoute() {
        var ports: [ReplySpeakerOverride.Port] = []
        let route = ReplySpeakerOverride { ports.append($0); return false }
        route.choose(outputs: ["wired"]) { Issue.record("The phone refused the speaker") }
        route.begin(generation: 1)
        route.end(generation: 1)
        route.begin(generation: 2)
        route.end(generation: 2)
        #expect(ports == [.speaker])
        #expect(!route.requested)
    }

    @Test func aFailedReleaseGetsAnotherChanceBeforeRecording() {
        var resets = 0
        let route = ReplySpeakerOverride { port in
            if port == .speaker { return true }
            resets += 1
            return resets > 1
        }
        route.choose(outputs: ["wired"]) {}
        route.begin(generation: 1)
        route.restoreIfIdle()
        #expect(resets == 0)
        route.end(generation: 1)
        #expect(resets == 1)
        route.restoreIfIdle()
        route.restoreIfIdle()
        #expect(resets == 2)
    }
}
