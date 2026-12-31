import Foundation
import Testing
@testable import OzenKit

@MainActor
struct CallWordsOutsideTests {
    private final class Phone {
        var isInFront = false
        var hasLockScreenCaptions = false
        var words: String?
        var posted: [AlertNotificationContent] = []
        var withdrawn = 0
    }

    private final class Ticks: @unchecked Sendable {
        private let stream: AsyncStream<Void>
        private let sink: AsyncStream<Void>.Continuation
        private let lock = NSLock()
        private var asked: [Duration] = []
        var waits: [Duration] { lock.withLock { asked } }
        init() { (stream, sink) = AsyncStream<Void>.makeStream() }
        func sleep(_ duration: Duration) async throws {
            lock.withLock { asked.append(duration) }
            for await _ in stream { return }
            throw CancellationError()
        }
        @MainActor func tick() async {
            _ = await eventually { !self.waits.isEmpty }
            let before = waits.count
            sink.yield()
            _ = await eventually { self.waits.count > before }
        }
    }

    private let phone = Phone()
    private let ticks = Ticks()
    private let outside: CallWordsOutside

    init() {
        outside = CallWordsOutside(.init(
            isInFront: { [phone] in phone.isInFront },
            isShownElsewhere: { [phone] in phone.hasLockScreenCaptions },
            words: { [phone] in phone.words },
            post: { [phone] in phone.posted.append($0) },
            withdraw: { [phone] _ in phone.withdrawn += 1 }
        ), sleep: ticks.sleep)
    }

    @Test func aPhoneThatStaysLockedGetsTheWordsInOneNoticeThatChanges() async {
        outside.callConnected()
        #expect(phone.posted.isEmpty, "iOS gets its time to open Ozen")
        await ticks.tick()
        phone.words = "Hi, it's Dana"
        await ticks.tick()
        await ticks.tick()
        phone.words = "Hi, it's Dana. Are you coming?"
        await ticks.tick()
        #expect(phone.posted.map(\.body) == ["", "Hi, it's Dana", "Hi, it's Dana. Are you coming?"])
        #expect(phone.posted.map(\.isQuiet) == [false, true, true], "one sound, not one for every sentence")
        #expect(Set(phone.posted.map(\.identifier)) == [CallWordsOutside.identifier])
        outside.callOver()
        #expect(phone.withdrawn == 1 && phone.posted.count == 3)
    }

    @Test func nothingIsPostedWhenOzenOrItsLockScreenCaptionsShowTheWords() async {
        phone.isInFront = true
        outside.callConnected()
        await ticks.tick()
        (phone.isInFront, phone.hasLockScreenCaptions) = (false, true)
        await ticks.tick()
        outside.callOver()
        #expect(phone.posted.isEmpty && phone.withdrawn == 0)
    }

    @Test func theNoticeGoesOnceOzenIsOpened() async {
        outside.callConnected()
        await ticks.tick()
        outside.cameToFront()
        #expect(phone.posted.count == 1 && phone.withdrawn == 1)
        phone.isInFront = true
        await ticks.tick()
        phone.isInFront = false
        await ticks.tick()
        #expect(phone.posted.count == 2, "locked again during the call")
        outside.callOver()
    }
}
