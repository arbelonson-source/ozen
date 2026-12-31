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

    private func ringing(takesCalls: Bool = true) -> PhoneRinging {
        line.connectsAtOnce = false
        let microphone = FakeCallMicrophone()
        return PhoneRinging(
            line: line, turn: CallSessionTurn(microphone), screen: screen, pushes: pushes,
            around: .init(
                takesCalls: { takesCalls }, callerText: { _ in "Unknown number" },
                lockScreenCaptionsShow: { false }, newestWords: { nil },
                isInFront: { true }, post: { _ in }, withdraw: { _ in }
            ),
            staysAwake: awake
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
        #expect(!awake.isHeld)
        pushes.push("c")
        awake.expire()
        #expect(!awake.isHeld, "iOS ends an app that doesn't let go in time")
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
