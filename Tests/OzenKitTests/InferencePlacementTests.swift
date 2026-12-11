import Foundation
import Testing
@testable import OzenKit

@Suite("InferencePlacement")
struct InferencePlacementTests {
    @Test func iOS27IsTheFirstThatKeepsABackgroundAppOffTheNeuralEngine() {
        #expect(!InferencePlacementPlan.restrictsBackgroundNeuralEngine(osMajorVersion: 26))
        #expect(InferencePlacementPlan.restrictsBackgroundNeuralEngine(osMajorVersion: 27))
        #expect(InferencePlacementPlan.restrictsBackgroundNeuralEngine(osMajorVersion: 28))
    }

    @Test func beforeIOS27TheModelStaysOnTheNeuralEngineWithThePhoneLocked() {
        var plan = InferencePlacementPlan(osMajorVersion: 26)
        #expect(plan.wanted(inBackground: false, at: 0) == .neuralEngine)
        #expect(plan.wanted(inBackground: true, at: 1) == .neuralEngine)
        #expect(plan.wanted(inBackground: false, at: 2) == .neuralEngine)
    }

    @Test func aNeuralEngineLoadThatFailedAfterThePhoneWasLockedIsTriedAgainOnTheProcessor() {
        #expect(InferencePlacementPlan.retry(afterFailedLoadOn: .neuralEngine, wantedNow: .cpuOnly) == .cpuOnly)
        #expect(InferencePlacementPlan.retry(afterFailedLoadOn: .neuralEngine, wantedNow: .neuralEngine) == nil)
        #expect(InferencePlacementPlan.retry(afterFailedLoadOn: .cpuOnly, wantedNow: .cpuOnly) == nil)
        #expect(InferencePlacementPlan.retry(afterFailedLoadOn: .cpuOnly, wantedNow: .neuralEngine) == nil)
    }

    @Test func onIOS27TheAppOnScreenUsesTheNeuralEngine() {
        var plan = InferencePlacementPlan(osMajorVersion: 27)
        #expect(plan.wanted(inBackground: false, at: 0) == .neuralEngine)
    }

    @Test func onIOS27LockingThePhoneMovesTheModelToTheProcessorAtOnce() {
        var plan = InferencePlacementPlan(osMajorVersion: 27)
        _ = plan.wanted(inBackground: false, at: 0)
        #expect(plan.wanted(inBackground: true, at: 0.1) == .cpuOnly)
    }

    @Test func startingWithThePhoneAlreadyLockedLoadsOnTheProcessor() {
        var plan = InferencePlacementPlan(osMajorVersion: 27)
        #expect(plan.wanted(inBackground: true, at: 0) == .cpuOnly)
    }

    @Test func aGlanceAtTheAppDoesNotLoadTheModelTwice() {
        var plan = InferencePlacementPlan(osMajorVersion: 27)
        _ = plan.wanted(inBackground: true, at: 0)
        #expect(plan.wanted(inBackground: false, at: 10) == .cpuOnly)
        #expect(plan.wanted(inBackground: false, at: 12) == .cpuOnly)
        #expect(plan.wanted(inBackground: true, at: 13) == .cpuOnly)
    }

    @Test func stayingOnScreenBringsTheNeuralEngineBack() {
        var plan = InferencePlacementPlan(osMajorVersion: 27)
        _ = plan.wanted(inBackground: true, at: 0)
        _ = plan.wanted(inBackground: false, at: 10)
        let back = 10 + InferencePlacementPlan.foregroundSettleSeconds
        #expect(plan.wanted(inBackground: false, at: back - 0.1) == .cpuOnly)
        #expect(plan.wanted(inBackground: false, at: back) == .neuralEngine)
        #expect(plan.wanted(inBackground: false, at: back + 60) == .neuralEngine)
    }

    @Test func theSettleStartsAgainAfterEveryLock() {
        var plan = InferencePlacementPlan(osMajorVersion: 27)
        _ = plan.wanted(inBackground: true, at: 0)
        _ = plan.wanted(inBackground: false, at: 1)
        _ = plan.wanted(inBackground: true, at: 3)
        _ = plan.wanted(inBackground: false, at: 4)
        #expect(plan.wanted(inBackground: false, at: 1 + InferencePlacementPlan.foregroundSettleSeconds) == .cpuOnly)
        #expect(plan.wanted(inBackground: false, at: 4 + InferencePlacementPlan.foregroundSettleSeconds) == .neuralEngine)
    }

    @Test func onlyNeuralEnginePassesSayHowFastThePhoneIs() {
        #expect(InferencePlacementPlan.countsTowardModelFit(.neuralEngine))
        #expect(!InferencePlacementPlan.countsTowardModelFit(.cpuOnly))
    }

    @Test func silenceAfterComingBackDoesNotPostponeTheNeuralEngine() {
        var plan = InferencePlacementPlan(osMajorVersion: 27)
        _ = plan.wanted(inBackground: true, at: 0)
        #expect(plan.wanted(inBackground: false, at: 100, onScreenSince: 10) == .neuralEngine)
    }

    @Test func aReturnOnlyJustMadeStillWaitsOutTheSettle() {
        var plan = InferencePlacementPlan(osMajorVersion: 27)
        _ = plan.wanted(inBackground: true, at: 0)
        #expect(plan.wanted(inBackground: false, at: 11, onScreenSince: 10) == .cpuOnly)
        #expect(plan.wanted(inBackground: false, at: 10 + InferencePlacementPlan.foregroundSettleSeconds, onScreenSince: 10) == .neuralEngine)
    }

    @Test func diagnosticsShowProcessorPassesOfAModelLoadedWithThePhoneLocked() {
        var cpu = PassTally()
        #expect(InferencePlacementPlan.processorSummary(cpu, moves: 0, loaded: .neuralEngine) == nil)
        #expect(InferencePlacementPlan.processorSummary(cpu, moves: 0, loaded: .cpuOnly) == "on the processor: \(cpu.summary), moves 0")
        cpu.recordLivePass(seconds: 3)
        #expect(InferencePlacementPlan.processorSummary(cpu, moves: 0, loaded: .neuralEngine) == "on the processor: \(cpu.summary), moves 0")
        #expect(InferencePlacementPlan.processorSummary(PassTally(), moves: 2, loaded: .neuralEngine) == "on the processor: \(PassTally().summary), moves 2")
    }
}
