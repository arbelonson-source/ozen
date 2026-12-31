import Foundation
import Testing
@testable import OzenKit

/// The same numbers and cases as Android's `CallVoiceQueueTest`.
struct CallVoiceQueueTests {
    private func taken(_ queue: CallVoiceQueue, _ frames: Int = 160) -> [Float] {
        [Float](unsafeUninitializedCapacity: frames) { buffer, count in
            queue.take(into: buffer)
            count = frames
        }
    }

    private func open() -> CallVoiceQueue {
        let queue = CallVoiceQueue()
        queue.isOpen = true
        return queue
    }

    @Test func aVoiceThatFallsBehindDropsItsOldestSound() {
        let queue = open()
        for piece in 0..<10 { queue.add([Float](repeating: Float(piece + 1) / 100, count: 1_600)) }
        let left = taken(queue, 16_000)
        #expect(CallVoiceQueue.limit == 6_400 && left.filter { $0 != 0 }.count == CallVoiceQueue.limit)
        #expect(left[0] == 0.07 && left[6_399] == 0.1 && left[6_400] == 0, "what is said now, not a minute ago")
        queue.add([Float](repeating: 0.5, count: 5_000) + [Float](repeating: 0.6, count: 6_400))
        #expect(taken(queue, 6_400).allSatisfy { $0 == 0.6 }, "one piece longer than all it holds")
    }

    @Test func loudSoundIsHeldAtFullScale() {
        let queue = open()
        queue.add([3, -3, .nan, 0.5] + [Float](repeating: 0, count: 1_600))
        #expect(Array(taken(queue)[0..<4]) == [1, -1, 0, 0.5])
    }

    @Test func nothingIsKeptOrPlayedWhileItIsClosed() {
        let queue = CallVoiceQueue()
        queue.add([Float](repeating: 0.5, count: 3_200))
        queue.isOpen = true
        #expect(taken(queue).allSatisfy { $0 == 0 }, "from before it was open")
        queue.add([Float](repeating: 0.5, count: 3_200))
        queue.isOpen = false
        #expect(taken(queue).allSatisfy { $0 == 0 })
        queue.isOpen = true
        #expect(taken(queue).allSatisfy { $0 == 0 }, "closing it forgot the rest")
    }

    /// The network brings the sound in uneven pieces. A little is held back
    /// first, and after every gap, so that a word isn't chopped up.
    @Test func aWordIsNotChoppedUp() {
        let queue = open()
        let piece = [Float](repeating: 0.5, count: 800)
        queue.add(piece)
        #expect(taken(queue).allSatisfy { $0 == 0 })
        queue.add(piece)
        for _ in 0..<10 { #expect(taken(queue).allSatisfy { $0 == 0.5 }) }
        #expect(taken(queue).allSatisfy { $0 == 0 }, "dry")
        queue.add([Float](repeating: 0.4, count: 160))
        #expect(taken(queue).allSatisfy { $0 == 0 })
        for _ in 0..<9 { _ = taken(queue) }
        #expect(taken(queue).allSatisfy { $0 == 0.4 }, "the end of a sentence isn't kept for the next one")
    }
}

@MainActor
struct CallVoiceTests {
    private final class Phone: CallVoiceHardware {
        var hasEarpiece = true
        var voiceOutputs: [SpeakingOutput.Kind] = [.earpiece]
        private(set) var plays = false
        private(set) var cancelsEcho = false
        private(set) var log: [String] = []
        func playVoice(from queue: CallVoiceQueue?, cancellingEcho: Bool) {
            (plays, cancelsEcho) = (queue != nil, cancellingEcho)
            log.append(queue == nil ? "stop" : cancellingEcho ? "play, no echo" : "play")
        }
        var allowsLoudspeaker = true
        /// What another part of the phone did can't be undone.
        var isStuck = false
        func useLoudspeaker(_ on: Bool) {
            if allowsLoudspeaker, hasEarpiece, !isStuck { voiceOutputs = [on ? .phoneSpeaker : .earpiece] }
            log.append(on ? "loud" : "ear")
        }
    }

    private final class Clock { var now = 100.0 }

    private let phone = Phone()
    private let clock = Clock()
    private let voice: CallVoice
    private let sound = CallSound()

    init() {
        voice = CallVoice { [clock] in clock.now }
        voice.hardware = phone
    }

    private func move(to outputs: [SpeakingOutput.Kind], byPerson: Bool = false, after seconds: Double = 5) {
        clock.now += seconds
        phone.voiceOutputs = outputs
        voice.routeChanged(byPerson: byPerson)
    }

    private func isHeard() -> Bool {
        sound.voice?([Float](repeating: 0.5, count: 1_600))
        defer { if voice.queue.isOpen { voice.queue.isOpen = false; voice.queue.isOpen = true } }
        return voice.queue.held > 0
    }

    @Test func itPlaysAtTheEarByItselfAndOnlyDuringTheCall() {
        #expect(sound.voice == nil)
        voice.begin(sound)
        #expect(isHeard() && phone.plays && !phone.cancelsEcho && voice.isAtTheEar && !voice.isAloud)
        voice.end()
        #expect(sound.voice == nil && !isHeard() && !phone.plays && !voice.isAtTheEar)
        voice.end()
        #expect(phone.log == ["play", "stop"])
    }

    @Test(arguments: SpeakingOutput.Kind.allCases) func itPlaysByItselfOnlyWhereOnePersonListens(_ output: SpeakingOutput.Kind) {
        phone.voiceOutputs = [output]
        voice.begin(sound)
        #expect(isHeard() == [.earpiece, .bluetooth, .hearingAid, .wired].contains(output))
        phone.voiceOutputs = [.wired, output]
        voice.routeChanged(byPerson: false)
        #expect(isHeard() == ![.car, .other].contains(output), "everyone around hears the other one")
        phone.voiceOutputs = []
        voice.routeChanged(byPerson: false)
        #expect(!isHeard())
    }

    @Test func theIPhonesOwnAudioButtonCounts() {
        voice.begin(sound)
        move(to: [.phoneSpeaker], byPerson: true)
        #expect(isHeard() && voice.isAloud && phone.cancelsEcho && !voice.isAtTheEar)
        move(to: [.phoneSpeaker])
        #expect(isHeard(), "chosen, it stays")
        move(to: [.bluetooth], byPerson: true)
        #expect(isHeard() && !voice.isAloud && !phone.cancelsEcho, "the sound alerts hear the room as it is again")
        phone.isStuck = true
        move(to: [.phoneSpeaker])
        #expect(!isHeard(), "a choice holds only until the sound goes elsewhere")
    }

    /// Everyone around would hear the caller, and a person who can't hear
    /// has no way of noticing.
    @Test func headphonesThatLeaveInTheMiddleOfASentenceDontMakeItLoud() {
        phone.voiceOutputs = [.wired]
        voice.begin(sound)
        sound.voice?([Float](repeating: 0.5, count: 3_200))
        #expect(voice.queue.held == 3_200)
        phone.isStuck = true
        move(to: [.phoneSpeaker])
        #expect(voice.queue.held == 0 && !isHeard(), "silent at once, with the rest of the sentence")
        #expect(phone.log == ["play", "ear"] && !phone.cancelsEcho)
        #expect(voice.isAloud, "as the iPhone's own button shows")
        move(to: [.earpiece], after: 0.1)
        #expect(isHeard() && voice.isAtTheEar && !voice.isAloud)
    }

    @Test func aSessionThatChangesItsCategoryDoesntMakeItLoud() async {
        var words = sound.listen().makeAsyncIterator()
        voice.begin(sound)
        phone.isStuck = true
        move(to: [.phoneSpeaker])
        for _ in 0..<5 { move(to: [.phoneSpeaker], after: 0.1) }
        #expect(!isHeard() && phone.log == ["play", "ear"], "asked once, not at every report that brings")
        move(to: [.phoneSpeaker])
        #expect(!isHeard() && phone.log == ["play", "ear", "ear"], "and again when it happens again")
        sound.hear([0.25])
        #expect(await words.next() == [0.25], "captions go on")
        phone.isStuck = false
        move(to: [.phoneSpeaker])
        #expect(isHeard() && phone.voiceOutputs == [.earpiece] && voice.isAtTheEar)
    }

    @Test func headphonesThatLeaveWhileAReplyIsSaidDontMakeTheCallerLoud() {
        phone.voiceOutputs = [.bluetooth]
        voice.begin(sound)
        voice.phoneSpeaks(true)
        move(to: [.phoneSpeaker])
        #expect(!isHeard() && phone.log == ["play"], "the caller hears the reply to its end")
        phone.isStuck = true
        voice.phoneSpeaks(false)
        #expect(!isHeard() && phone.log == ["play", "ear"])
        move(to: [.earpiece], after: 0.1)
        #expect(isHeard())
    }

    /// iOS gives a button's reason for what Ozen does itself, and says it late.
    @Test func whatOzenDidItselfIsNoChoice() {
        voice.begin(sound)
        voice.phoneSpeaks(true)
        phone.isStuck = true
        voice.phoneSpeaks(false)
        move(to: [.phoneSpeaker], byPerson: true, after: 0.2)
        #expect(!isHeard(), "still there from the reply")
        move(to: [.earpiece], byPerson: true, after: 0.2)
        #expect(isHeard())
        move(to: [.phoneSpeaker], byPerson: true, after: 0.2)
        #expect(isHeard(), "this one was a button")
        phone.voiceOutputs = [.earpiece]
        voice.routeChanged(byPerson: true)
        voice.phoneSpeaks(true)
        voice.phoneSpeaks(false)
        move(to: [.phoneSpeaker], byPerson: true, after: 1.5)
        #expect(isHeard(), "and so was this, long after the reply")
    }

    @Test func aChoiceHoldsWhileIOSStillGetsThere() {
        voice.begin(sound)
        phone.isStuck = true
        voice.setAloud(true)
        move(to: [.earpiece], after: 0.1)
        move(to: [.phoneSpeaker], after: 0.1)
        #expect(isHeard() && voice.isAloud && phone.cancelsEcho && phone.log.filter { $0 == "ear" }.isEmpty)
    }

    @Test func aPersonCanChooseTheLoudspeakerWhereSomethingElseSentTheCall() {
        voice.begin(sound)
        phone.isStuck = true
        move(to: [.phoneSpeaker])
        #expect(!isHeard() && voice.isAloud)
        voice.setAloud(true)
        #expect(isHeard() && phone.cancelsEcho)
    }

    @Test func theSettingDecidesHowEachCallBegins() {
        voice.setting = { .aloud }
        voice.begin(sound)
        #expect(isHeard() && voice.isAloud && phone.cancelsEcho && phone.voiceOutputs == [.phoneSpeaker])
        move(to: [.phoneSpeaker])
        #expect(isHeard(), "it counts as a choice")
        voice.setAloud(false)
        #expect(isHeard() && !voice.isAloud && voice.isAtTheEar)
        voice.end()
        voice.begin(sound)
        #expect(voice.isAloud, "the next call begins with it again")
        voice.end()
        voice.setting = { .ear }
        voice.begin(sound)
        #expect(!voice.isAloud && isHeard() && voice.isAtTheEar)
    }

    @Test(arguments: [SpeakingOutput.Kind.wired, .bluetooth, .hearingAid]) func theSettingLeavesHeadphonesAndHearingAidsAlone(_ output: SpeakingOutput.Kind) {
        voice.setting = { .aloud }
        phone.voiceOutputs = [output]
        voice.begin(sound)
        #expect(isHeard() && !voice.isAloud && phone.voiceOutputs == [output] && phone.log == ["play"])
        phone.isStuck = true
        move(to: [.phoneSpeaker])
        #expect(!isHeard(), "whoever wore them wasn't loud before")
    }

    @Test func turnedOffItPlaysNowhereUntilThisCallIsAskedTo() {
        voice.setting = { .off }
        voice.begin(sound)
        #expect(!isHeard() && !voice.isAloud && !voice.isAtTheEar && sound.voice != nil)
        for output in SpeakingOutput.Kind.allCases {
            move(to: [output])
            #expect(!isHeard(), "\(output)")
        }
        phone.voiceOutputs = [.earpiece]
        voice.setAloud(true)
        #expect(isHeard() && phone.cancelsEcho)
        voice.setAloud(false)
        #expect(!isHeard() && !voice.isAtTheEar && !phone.cancelsEcho)
        voice.setAloud(true)
        voice.end()
        voice.begin(sound)
        #expect(!isHeard() && !voice.isAloud)
    }

    @Test func anIPadStaysSilentUntilItIsAskedToBeLoud() {
        phone.hasEarpiece = false
        phone.voiceOutputs = [.phoneSpeaker]
        voice.begin(sound)
        voice.routeChanged(byPerson: false)
        #expect(!isHeard() && !phone.cancelsEcho)
        voice.routeChanged(byPerson: true)
        #expect(isHeard() && phone.cancelsEcho)
        voice.setAloud(false)
        voice.routeChanged(byPerson: true)
        #expect(!isHeard(), "that was Ozen's own button turning it off")
        voice.end()
        voice.setting = { .aloud }
        voice.begin(sound)
        #expect(isHeard() && voice.isAloud && phone.cancelsEcho)
    }

    @Test func ozensOwnButtonIsAChoiceForOneCall() {
        voice.setAloud(true)
        #expect(phone.log.isEmpty, "no call")
        voice.begin(sound)
        voice.setAloud(true)
        #expect(isHeard() && voice.isAloud && phone.log == ["play", "loud", "play, no echo"])
        voice.setAloud(true)
        #expect(phone.log.count == 3)
        voice.end()
        #expect(phone.voiceOutputs == [.earpiece] && !voice.isAloud)
        let next = CallSound()
        voice.begin(next)
        #expect(!voice.isAloud && !phone.cancelsEcho && next.voice != nil)
        voice.setAloud(true)
        voice.setAloud(false)
        #expect(!voice.isAloud && phone.voiceOutputs == [.earpiece] && !phone.cancelsEcho)
    }

    /// The caller hears a typed reply through the microphone, which echo
    /// cancelling would take it out of.
    @Test(arguments: [true, false]) func aReplyThePhoneSaysAloudReachesTheCaller(wasAloud: Bool) {
        voice.begin(sound)
        if wasAloud { voice.setAloud(true) }
        voice.phoneSpeaks(true)
        #expect(phone.voiceOutputs == [.phoneSpeaker] && !phone.cancelsEcho && !isHeard(), "and the caller isn't sent back to themselves")
        voice.routeChanged(byPerson: true)
        #expect(voice.isAloud && !isHeard() && !voice.isAtTheEar, "as the iPhone's own button shows for that moment")
        voice.phoneSpeaks(false)
        voice.routeChanged(byPerson: true)
        #expect(phone.voiceOutputs == [wasAloud ? .phoneSpeaker : .earpiece] && phone.cancelsEcho == wasAloud && isHeard())
        #expect(voice.isAloud == wasAloud && voice.isAtTheEar == !wasAloud)
    }

    /// Whatever happens, in whatever order: loud only after a choice.
    @Test(arguments: [false, true]) func nothingButAChoiceMakesItLoud(isStuck: Bool) {
        enum Step: CaseIterable { case buttonOn, buttonOff, headphones, sentThere, ozenOn, ozenOff, speaks, spoken }
        for number in 0..<(8 * 8 * 8 * 8) {
            let phone = Phone(), voice = CallVoice { [clock] in clock.now }, sound = CallSound()
            voice.hardware = phone
            voice.begin(sound)
            phone.isStuck = isStuck
            var rest = number, steps: [Step] = [], isChosen = false
            for _ in 0..<4 {
                let step = Step.allCases[rest % 8]
                rest /= 8
                steps.append(step)
                clock.now += 5
                switch step {
                case .buttonOn: (isChosen, phone.voiceOutputs) = (true, [.phoneSpeaker])
                case .buttonOff: (isChosen, phone.voiceOutputs) = (false, [.earpiece])
                case .headphones: (isChosen, phone.voiceOutputs) = (false, [.wired])
                case .sentThere: phone.voiceOutputs = [.phoneSpeaker]
                case .ozenOn: (isChosen, _) = (true, voice.setAloud(true))
                case .ozenOff: (isChosen, _) = (false, voice.setAloud(false))
                case .speaks: voice.phoneSpeaks(true)
                case .spoken: voice.phoneSpeaks(false)
                }
                voice.routeChanged(byPerson: step == .buttonOn || step == .buttonOff)
                let isLoud = phone.voiceOutputs.contains(.phoneSpeaker)
                if isLoud, voice.queue.isOpen { #expect(isChosen && phone.cancelsEcho, "\(steps)") }
                #expect(voice.isAloud == isLoud, "\(steps)")
            }
        }
    }

    /// Whatever happens, in whatever order, Ozen says what iOS does.
    @Test func ozenAndTheIPhonesAudioButtonNeverDisagree() {
        enum Step: CaseIterable { case buttonOn, buttonOff, headphones, ozenOn, ozenOff, speaks, spoken }
        for number in 0..<(7 * 7 * 7 * 7) {
            let phone = Phone(), voice = CallVoice(), sound = CallSound()
            voice.hardware = phone
            voice.begin(sound)
            var rest = number, steps: [Step] = [], speaks = false
            for _ in 0..<4 {
                let step = Step.allCases[rest % 7]
                rest /= 7
                steps.append(step)
                switch step {
                case .buttonOn: phone.voiceOutputs = [.phoneSpeaker]
                case .buttonOff: phone.voiceOutputs = [.earpiece]
                case .headphones: phone.voiceOutputs = [.wired]
                case .ozenOn: voice.setAloud(true)
                case .ozenOff: voice.setAloud(false)
                case .speaks: (speaks, _) = (true, voice.phoneSpeaks(true))
                case .spoken: (speaks, _) = (false, voice.phoneSpeaks(false))
                }
                voice.routeChanged(byPerson: true)
                let isLoud = phone.voiceOutputs == [.phoneSpeaker]
                #expect(voice.isAloud == isLoud, "\(steps)")
                #expect(voice.queue.isOpen != speaks, "\(steps)")
                #expect(phone.cancelsEcho == (isLoud && !speaks), "\(steps)")
                #expect(voice.isAtTheEar == (phone.voiceOutputs == [.earpiece] && !speaks), "the ear sensor, \(steps)")
            }
            voice.end()
            #expect(!voice.isAloud && !voice.isAtTheEar && phone.voiceOutputs != [.phoneSpeaker], "\(steps)")
        }
    }

    @Test func aLoudspeakerIOSRefusesIsNotShownAsOn() {
        phone.allowsLoudspeaker = false
        voice.begin(sound)
        voice.setAloud(true)
        #expect(!voice.isAloud && isHeard() && !phone.cancelsEcho && voice.isAtTheEar)
    }

    @Test func theEarSensorIsOnOnlyWhileTheVoicePlaysInTheEarpiece() {
        var sensor: [Bool] = []
        voice.onEar = { sensor.append($0) }
        voice.begin(sound)
        phone.voiceOutputs = [.bluetooth]
        voice.routeChanged(byPerson: false)
        #expect(sensor == [true, false])
        phone.voiceOutputs = [.earpiece]
        voice.routeChanged(byPerson: false)
        voice.end()
        #expect(sensor == [true, false, true, false], "off with the call, so the words can be read")
    }

    @Test func aReplyInHeadphonesStaysThere() {
        phone.voiceOutputs = [.hearingAid]
        voice.begin(sound)
        voice.phoneSpeaks(true)
        #expect(phone.voiceOutputs == [.hearingAid] && !isHeard())
        voice.end()
        voice.phoneSpeaks(false)
        #expect(phone.log == ["play", "stop"])
        voice.begin(sound)
        #expect(isHeard())
    }
}
