import Foundation
import Testing
@testable import OzenKit

@Suite("Failed model downloads")
struct FailedModelDownloadsTests {
    private struct Offline: Error {}

    @Test("a download that threw is remembered for that model only")
    func failureIsRemembered() {
        var failed = FailedModelDownloads()
        failed.started("small")
        failed.ended("small", error: Offline())
        #expect(failed.hasFailed("small"))
        #expect(!failed.hasFailed("base"))
    }

    @Test("a download that finished leaves nothing behind")
    func successLeavesNothing() {
        var failed = FailedModelDownloads()
        failed.started("small")
        failed.ended("small", error: nil)
        #expect(!failed.hasFailed("small"))
    }

    @Test("trying again clears the mark, and a second failure sets it again")
    func retryClears() {
        var failed = FailedModelDownloads()
        failed.ended("small", error: Offline())
        failed.started("small")
        #expect(!failed.hasFailed("small"))
        failed.ended("small", error: Offline())
        #expect(failed.hasFailed("small"))
        failed.started("small")
        failed.ended("small", error: nil)
        #expect(!failed.hasFailed("small"))
    }

    @Test("a download the app stopped itself is not a failure")
    func stoppedIsNotFailure() {
        var failed = FailedModelDownloads()
        failed.ended("small", error: CancellationError())
        failed.ended("base", error: URLError(.cancelled))
        #expect(!failed.hasFailed("small"))
        #expect(!failed.hasFailed("base"))
        #expect(FailedModelDownloads.isStop(CancellationError()))
        #expect(FailedModelDownloads.isStop(URLError(.cancelled)))
        #expect(!FailedModelDownloads.isStop(URLError(.notConnectedToInternet)))
    }

    @Test("a stop does not hide an earlier failure of the same model")
    func stopKeepsEarlierFailure() {
        var failed = FailedModelDownloads()
        failed.ended("small", error: Offline())
        failed.ended("small", error: CancellationError())
        #expect(failed.hasFailed("small"))
    }

    private struct Wrapped: Error {}

    @Test("a download the app stopped is not a failure, whatever error the library wraps the stop in")
    func appStopIsNotFailureWhateverTheError() {
        var failed = FailedModelDownloads()
        let run = failed.started("small")
        failed.appStopping("small")
        failed.ended("small", run: run, error: Wrapped())
        #expect(!failed.hasFailed("small"))
    }

    @Test("a stop asked for after the download ended changes nothing for the next try")
    func lateStopDoesNotHideTheNextFailure() {
        var failed = FailedModelDownloads()
        let first = failed.started("small")
        failed.ended("small", run: first, error: nil)
        failed.appStopping("small")
        let second = failed.started("small")
        failed.ended("small", run: second, error: Wrapped())
        #expect(failed.hasFailed("small"))
    }

    @Test("the end of a stopped try does not mark a newer try of the same model")
    func staleEndIsIgnored() {
        var failed = FailedModelDownloads()
        let old = failed.started("small")
        failed.appStopping("small")
        let new = failed.started("small")
        failed.ended("small", run: old, error: Wrapped())
        #expect(!failed.hasFailed("small"))
        failed.ended("small", run: new, error: Wrapped())
        #expect(failed.hasFailed("small"))
    }

    @Test("forgetting a model, or learning it is installed, clears its mark")
    func forgetClears() {
        var failed = FailedModelDownloads()
        failed.ended("small", error: Offline())
        failed.ended("base", error: Offline())
        failed.ended("tiny", error: Offline())
        failed.forget("small")
        failed.forget(installed: ["base"])
        #expect(!failed.hasFailed("small"))
        #expect(!failed.hasFailed("base"))
        #expect(failed.hasFailed("tiny"))
    }

    @Test("a stop that arrives after the mark was forgotten does not bring it back")
    func forgetThenStopStaysClear() {
        var failed = FailedModelDownloads()
        let run = failed.started("small")
        failed.appStopping("small")
        failed.forget("small")
        failed.ended("small", run: run, error: Wrapped())
        #expect(!failed.hasFailed("small"))
    }
}
