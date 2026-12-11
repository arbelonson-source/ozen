import Testing
@testable import OzenKit

struct NetworkReturnResetTests {
    @Test func firstReturnRestartsTheBackoff() {
        var gate = NetworkReturnReset()
        let verdict1 = gate.allows(at: 1_000)
        #expect(verdict1)
    }

    @Test func repeatedFlapsDoNotRestartOrShortenTheWait() {
        var gate = NetworkReturnReset()
        let verdict2 = gate.allows(at: 1_000)
        #expect(verdict2)
        for flap in 1...20 {
            let verdict3 = gate.allows(at: 1_000 + Double(flap) * 20)
            #expect(!verdict3, "flap \(flap)")
        }
    }

    @Test func returnAfterTheLongestBackoffRestartsIt() {
        var gate = NetworkReturnReset()
        let verdict4 = gate.allows(at: 1_000)
        #expect(verdict4)
        let verdict5 = gate.allows(at: 1_599)
        #expect(!verdict5)
        let verdict6 = gate.allows(at: 1_600)
        #expect(verdict6)
    }

    @Test func downloadThatMovedForwardLetsTheNextReturnRestartOnce() {
        var gate = NetworkReturnReset()
        let verdict7 = gate.allows(at: 1_000)
        #expect(verdict7)
        gate.noteDownload(0.3)
        let verdict8 = gate.allows(at: 1_030)
        #expect(verdict8)
        let verdict9 = gate.allows(at: 1_060)
        #expect(!verdict9)
    }

    @Test func listeningAgainStartsFresh() {
        var gate = NetworkReturnReset()
        let verdict10 = gate.allows(at: 1_000)
        #expect(verdict10)
        gate.clear()
        let verdict11 = gate.allows(at: 1_010)
        #expect(verdict11)
    }

    @Test func reportThatHasNotAdvancedIsNotProgress() {
        var gate = NetworkReturnReset()
        let verdict12 = gate.allows(at: 1_000)
        #expect(verdict12)
        gate.noteDownload(0)
        let verdict13 = gate.allows(at: 1_030)
        #expect(!verdict13)
        gate.noteDownload(0.2)
        gate.noteDownload(0.2)
        let verdict14 = gate.allows(at: 1_060)
        #expect(verdict14)
        gate.noteDownload(0.2)
        let verdict15 = gate.allows(at: 1_090)
        #expect(!verdict15)
    }

    @Test func blockedReturnSaysHowLongIsLeftAndAskingDoesNotUseItUp() {
        var gate = NetworkReturnReset()
        let verdict16 = gate.allows(at: 1_000)
        #expect(verdict16)
        #expect(gate.waitLeft(at: 1_600) == 0)
        #expect(gate.waitLeft(at: 1_020) == 580)
        #expect(gate.waitLeft(at: 1_020) == 580)
        gate.noteDownload(0.5)
        #expect(gate.waitLeft(at: 1_020) == 0)
    }
}
