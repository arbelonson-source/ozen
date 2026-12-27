import Testing
@testable import OzenKit

@Suite("MemoryRelief")
struct MemoryReliefTests {
    @Test("captions not running: every kept engine goes")
    func everythingGoesWhenNothingRuns() {
        let plan = MemoryRelief.plan(cachedEngines: ["a", "b"], inUse: ["a"], captionsRunning: false)
        #expect(Set(plan.enginesToDrop) == ["a", "b"])
    }

    @Test("captions running: the engine in use stays, the spare ones go")
    func spareEnginesGoWhileRunning() {
        let plan = MemoryRelief.plan(cachedEngines: ["a", "b", "c"], inUse: ["b"], captionsRunning: true)
        #expect(Set(plan.enginesToDrop) == ["a", "c"])
    }

    @Test("captions running with nothing spare: nothing goes")
    func nothingSpare() {
        let plan = MemoryRelief.plan(cachedEngines: ["a"], inUse: ["a"], captionsRunning: true)
        #expect(plan.enginesToDrop.isEmpty)
        #expect(plan.journalNote == nil)
    }

    @Test("several engines in use all stay")
    func severalInUse() {
        let plan = MemoryRelief.plan(cachedEngines: ["a", "b", "c"], inUse: ["a", "b"], captionsRunning: true)
        #expect(plan.enginesToDrop == ["c"])
    }

    @Test("the journal note says how many spare models went and that captions carry on")
    func journalNote() {
        let one = MemoryRelief.plan(cachedEngines: ["a", "b"], inUse: ["a"], captionsRunning: true)
        #expect(one.journalNote == "memory warning: let go of 1 spare engine, captions carry on")
        let two = MemoryRelief.plan(cachedEngines: ["a", "b", "c"], inUse: ["a"], captionsRunning: true)
        #expect(two.journalNote == "memory warning: let go of 2 spare engines, captions carry on")
    }

    @Test("with captions not running the journal has nothing to add: the warning line already says it")
    func noNoteWhenStopped() {
        let plan = MemoryRelief.plan(cachedEngines: ["a"], inUse: [], captionsRunning: false)
        #expect(plan.journalNote == nil)
    }
}
