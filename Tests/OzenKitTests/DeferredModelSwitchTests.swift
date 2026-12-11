import Testing
@testable import OzenKit

@Suite("A model waiting for its download before it takes over")
struct DeferredModelSwitchTests {
    @Test("it takes over once, from the model it was keeping")
    func takesOver() {
        var deferred = DeferredModelSwitch()
        _ = deferred.supersede()
        let request = deferred.request
        deferred.wait(for: "small", keeping: "base")
        #expect(deferred.isCurrent(request))
        let first = deferred.take(request, current: "base")
        let again = deferred.take(request, current: "base")
        #expect(first)
        #expect(!again)
    }

    @Test("a later language change supersedes it and is told what was waiting")
    func superseded() {
        var deferred = DeferredModelSwitch()
        _ = deferred.supersede()
        let first = deferred.request
        deferred.wait(for: "small", keeping: "base")
        let dropped = deferred.supersede()
        #expect(dropped.kept == "base")
        #expect(dropped.wanted == "small")
        #expect(!deferred.isCurrent(first))
        let taken = deferred.take(first, current: "base")
        #expect(!taken)
    }

    @Test("a model picked by hand drops it, even when the pick returns to the model being kept")
    func pickedByHand() {
        var deferred = DeferredModelSwitch()
        _ = deferred.supersede()
        let request = deferred.request
        deferred.wait(for: "small", keeping: "base")
        _ = deferred.supersede()
        let taken = deferred.take(request, current: "base")
        #expect(!taken)
    }

    @Test("an abandoned download is stopped unless something else still needs that model")
    func stopsOnlyWhatNothingElseNeeds() {
        #expect(DeferredModelSwitch.toStop("small", stillNeeded: ["base", nil]) == "small")
        #expect(DeferredModelSwitch.toStop("small", stillNeeded: ["small", nil]) == nil)
        #expect(DeferredModelSwitch.toStop("small", stillNeeded: ["base", "small"]) == nil)
        #expect(DeferredModelSwitch.toStop(nil, stillNeeded: ["base"]) == nil)
    }

    @Test("a pick by hand is overtaken by a newer pick, not by a change of language")
    func newerPickWins() {
        var deferred = DeferredModelSwitch()
        let older = deferred.pickByHand()
        _ = deferred.supersede()
        #expect(deferred.isLatestPick(older.pick))
        let newer = deferred.pickByHand()
        #expect(!deferred.isLatestPick(older.pick))
        #expect(deferred.isLatestPick(newer.pick))
    }

    @Test("a pick by hand drops the waiting switch and is told what was waiting")
    func pickDropsTheSwitch() {
        var deferred = DeferredModelSwitch()
        _ = deferred.supersede()
        let request = deferred.request
        deferred.wait(for: "small", keeping: "base")
        let picked = deferred.pickByHand()
        #expect(picked.wanted == "small")
        #expect(!deferred.isCurrent(request))
    }
}
