import Foundation
import Testing
@testable import OzenKit

@MainActor
struct LockScreenCaptionActivityQueueTests {
    @Test("Closing immediately after Stop waits for the pending lock-screen removal")
    func terminationAfterStop() {
        let removed = DispatchSemaphore(value: 0)
        let queue = LockScreenCaptionActivityQueue(terminationWait: .never) { ids in
            try? await Task.sleep(for: .milliseconds(100))
            if ids == ["captions"] { removed.signal() }
        }
        queue.activityID = "captions"
        queue.end()
        #expect(queue.activityID == nil)
        queue.endForTermination()
        #expect(removed.wait(timeout: .now()) == .success)
    }

    @Test("Closing gives up on a lock-screen removal that never finishes")
    func terminationWaitIsCapped() {
        let removed = DispatchSemaphore(value: 0)
        let queue = LockScreenCaptionActivityQueue(terminationWait: .milliseconds(50)) { _ in
            try? await Task.sleep(for: .seconds(600))
            removed.signal()
        }
        queue.activityID = "captions"
        queue.endForTermination()
        #expect(queue.activityID == nil)
        #expect(removed.wait(timeout: .now()) == .timedOut)
    }
}
