import Foundation
import Testing
@testable import OzenKit

@MainActor
struct CallInterfaceTests {
    @Test func answeringIsTheOnlyWayIntoACallAndOpensTheMicrophoneOnlyOnceConnected() {
        let line = FakeCallLine()
        line.connectsAtOnce = false
        var phases: [CallPhase] = []
        line.onPhaseChange = { phases.append($0) }
        line.ring(name: "Dana", id: "1")
        line.connect()
        let dana = IncomingCall(id: "1", name: "Dana")
        #expect(line.phase == .ringing(dana))
        line.answer()
        #expect(line.phase == .connecting(dana))
        #expect(!line.sendsMicrophone)
        #expect(line.sound == nil)
        line.connect(at: 100)
        #expect(line.sendsMicrophone)
        line.sound?.sendRoom([0.5])
        line.isMuted = true
        line.sound?.sendRoom([0.25])
        line.isMuted = false
        let sound = line.sound
        line.hangUp()
        sound?.sendRoom([0.125])
        #expect(line.toCaller.samples == [0.5])
        #expect(phases == [.ringing(dana), .connecting(dana), .connected(dana, since: 100), .ended(dana, .hungUp)])
        line.clearEnded()
        #expect(line.phase == .idle)
    }

    @Test func aLineCanBeReadyWithNoLinkToHandOut() {
        let line = FakeCallLine()
        #expect(line.link == FakeCallLine.exampleLink)
        line.makeNewLink()
        #expect(line.link != nil && line.link != FakeCallLine.exampleLink)
        line.change(to: .ready, needsAwayAddress: true)
        #expect(line.state == .ready && line.link == nil && line.needsAwayAddress)
    }

    @Test func nothingRingsWhenItMayNot() {
        let line = FakeCallLine()
        line.mayRing = { $0.source == .line }
        line.ring(name: "Dana")
        #expect(line.phase == .idle)
        line.ring(from: "+972501234567", source: .line, id: "2")
        #expect(line.phase == .ringing(IncomingCall(id: "2", source: .line, from: "+972501234567")))
    }

    @Test func aCallAPushAnnouncedRingsAtOnceAndOnlyOnce() {
        let line = FakeCallLine(state: .off)
        let call = IncomingCall(id: "7", source: .line, from: "0501234567")
        line.open(for: call)
        #expect(line.state == .ready && line.phase == .ringing(call))
        line.decline()
        line.open(for: call)
        #expect(line.phase == .ended(call, .declined))
        line.registerDevice(pushToken: "abc", sandbox: true)
        #expect(line.device?.pushToken == "abc" && line.device?.sandbox == true)
    }

    @Test func whatTheCallerSaysBeforeAnyoneListensIsKept() async {
        let sound = CallSound()
        sound.hear([0.1])
        let first = sound.listen()
        sound.hear([0.2])
        let second = sound.listen()
        sound.hear([0.3])
        sound.stopListening()
        sound.hear([0.35])
        let third = sound.listen()
        sound.finish()
        sound.hear([0.4])
        var heard: [Float] = []
        for await chunk in first { heard += chunk }
        #expect(heard == [0.1, 0.2])
        heard = []
        for await chunk in second { heard += chunk }
        #expect(heard == [0.3])
        heard = []
        for await chunk in third { heard += chunk }
        #expect(heard == [0.35])
    }

    @Test func callsAreOffInSettingsUntilTurnedOnAndAreSaved() throws {
        #expect(AppSettings.default.calls == CallSettings(takesCalls: false, nameShownToCallers: "", showsCallerWhatWasHeard: true, usesSimpleScreen: false, callerVoice: .ear))
        var settings = AppSettings.default
        settings.calls = CallSettings(takesCalls: true, nameShownToCallers: "Noa", showsCallerWhatWasHeard: false, usesSimpleScreen: true, callerVoice: .aloud)
        let saved = try JSONEncoder().encode(settings)
        #expect(String(decoding: saved, as: UTF8.self).contains(#""usesSimpleScreen":true"#))
        #expect(String(decoding: saved, as: UTF8.self).contains(#""callerVoice":"aloud""#))
        #expect(try JSONDecoder().decode(AppSettings.self, from: saved).calls == settings.calls)
        let damaged = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"calls":{"takesCalls":"yes","usesSimpleScreen":7,"callerVoice":"shouted","nameShownToCallers":"Noa"}}"#.utf8))
        #expect(damaged.calls == CallSettings(nameShownToCallers: "Noa"))
        let older = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"calls":{"takesCalls":true}}"#.utf8))
        #expect(older.calls == CallSettings(takesCalls: true) && older.calls.callerVoice == .ear, "settings from before there was a choice")
        #expect(CallerVoice.allCases.map(\.rawValue) == ["ear", "aloud", "off"], "Android saves the same words")
    }
}
