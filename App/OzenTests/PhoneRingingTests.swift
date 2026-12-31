import Foundation
import Testing
import UIKit
import OzenKit
import OzenPlatform
@testable import Ozen

@MainActor
private final class FakeBackgroundWork: BackgroundWorkHolding {
    private(set) var isHeld = false
    private var onExpire: (@MainActor () -> Void)?
    func begin(onExpire: @escaping @MainActor () -> Void) {
        isHeld = true
        self.onExpire = onExpire
    }
    func end() { isHeld = false }
    func expire() { onExpire?() }
}

@MainActor
struct PhoneRingingTests {
    private let line = FakeCallLine(state: .off)
    private let screen = FakeCallScreen()
    private let pushes = FakePushes()
    private let awake = FakeBackgroundWork()

    private final class Outside {
        var isInFront = true
        var words: String?
        var posted: [AlertNotificationContent] = []
        var withdrawn = 0
    }

    private let outside = Outside()
    private let clock = StepClock()

    private func ringing(takesCalls: Bool = true) -> PhoneRinging {
        line.connectsAtOnce = false
        let microphone = FakeCallMicrophone()
        return PhoneRinging(
            line: line, turn: CallSessionTurn(microphone), screen: screen, pushes: pushes,
            around: .init(
                takesCalls: { takesCalls }, callerText: { _ in "Unknown number" },
                newestWords: { [outside] in outside.words }, isInFront: { [outside] in outside.isInFront },
                post: { [outside] in outside.posted.append($0) }, withdraw: { [outside] _ in outside.withdrawn += 1 }
            ),
            staysAwake: awake,
            sleep: { [clock] in try await clock.sleep($0) }
        )
    }

    @Test func beingMadeIsEnoughForAPushToRing() {
        let ringing = ringing()
        #expect(pushes.isRegistered, "a push can be what started the app")
        pushes.push("a", from: "")
        #expect(screen.shown.values.first == SystemCaller(number: nil, text: "Unknown number"))
        #expect(ringing.ringer.ringsOnThePhone && awake.isHeld)
    }

    @Test func ozenStaysAwakeWhileItRingsAndUntilItConnects() async {
        let ringing = ringing()
        pushes.push("a")
        screen.accept()
        #expect(awake.isHeld)
        line.connect()
        #expect(!awake.isHeld, "the call's own sound keeps it awake from here")
        line.end(.callerLeft)
        pushes.push("b")
        #expect(awake.isHeld)
        line.end(.callerLeft)
        #expect(!awake.isHeld, "nobody spoke, so nothing is left to write")
        pushes.push("c")
        awake.expire()
        #expect(!awake.isHeld, "iOS ends an app that doesn't let go in time")
        line.end(.callerLeft)
        _ = ringing
    }

    /// On a locked phone iOS stops Ozen soon after the call's sound does.
    @Test func ozenStaysAwakeUntilTheLastWordsAreWritten() async {
        let ringing = ringing()
        let wait = PhoneRinging.lastWords
        pushes.push("a")
        screen.accept()
        line.connect()
        line.end(.callerLeft)
        #expect(awake.isHeld)
        await soon("it waits") { clock.waits.contains(wait) }
        line.clearEnded()
        clock.pass(wait - 1)
        #expect(awake.isHeld, "also once the screen has put the call away")
        clock.pass(1)
        await soon("it lets go") { !awake.isHeld }

        pushes.push("b")
        screen.accept()
        line.connect()
        line.end(.callerLeft)
        await soon("it waits again") { clock.waits.contains(wait) }
        pushes.push("c")
        for _ in 0..<20 { await Task.yield() }
        #expect(!clock.waits.contains(wait))
        clock.pass(wait)
        for _ in 0..<20 { await Task.yield() }
        #expect(awake.isHeld, "the end of the call before doesn't let the next one's ring go")
        line.end(.callerLeft)
        #expect(!awake.isHeld)
        _ = ringing
    }

    private func pass(_ looks: Int) async {
        for _ in 0..<looks {
            await soon("it looks around") { clock.waits.contains(0.4) }
            clock.pass(0.4)
            for _ in 0..<20 { await Task.yield() }
        }
    }

    @Test func acceptWithoutOzenComingUpPutsTheWordsInANoticeUntilTheCallIsOver() async {
        let ringing = ringing()
        outside.isInFront = false
        pushes.push("a")
        await soon("the ring has its limit") { !clock.waits.isEmpty }
        #expect(!clock.waits.contains(0.4), "nobody has answered yet")
        screen.accept()
        await pass(2)
        #expect(outside.posted.count == 1 && !line.phase.isConnected, "within a second of Accept, not of the connection")
        line.connect()
        outside.words = "Hi, it's Dana."
        await pass(5)
        #expect(outside.posted.map(\.body) == ["", "Hi, it's Dana."])
        line.end(.callerLeft)
        #expect(outside.withdrawn == 1)
        _ = ringing
    }

    @Test func aCallAnsweredOnOzensOwnCardNeedsNoNotice() async {
        let ringing = ringing()
        line.open()
        line.ring(name: "Dana")
        line.answer()
        line.connect()
        for _ in 0..<50 { await Task.yield() }
        #expect(clock.waits.isEmpty && outside.posted.isEmpty)
        line.end(.callerLeft)
        _ = ringing
    }

    @Test func aPhoneThatTakesNoCallsAsksAppleForNothing() {
        _ = ringing(takesCalls: false)
        #expect(!pushes.isRegistered && line.state == .off && line.device == nil)
    }

    @Test func theButtonThatOpensOzenHasAShape() throws {
        let image = try #require(PhoneRinging.icon.flatMap(UIImage.init(data:)))
        #expect(image.size.width == image.size.height)
        let picture = try #require(image.cgImage)
        var pixels = [UInt8](repeating: 0, count: picture.width * picture.height)
        let context = try #require(CGContext(
            data: &pixels, width: picture.width, height: picture.height, bitsPerComponent: 8, bytesPerRow: picture.width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue
        ))
        context.draw(picture, in: CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
        let share = Double(pixels.count { $0 > 128 }) / Double(pixels.count)
        #expect((0.15...0.85).contains(share), "iOS draws only the shape: a full square or nothing would be no button")
    }
}
