import Foundation
import Testing
@testable import OzenKit

struct RoomClockTests {
    private final class Hands: @unchecked Sendable { var time = 100.0 }

    private func played(_ count: Int, latency: Double = 0.1, told: (Int) -> Bool = { _ in false }, arrives: (Int, Double) -> Double) -> [(real: Double, said: Double?)] {
        let hands = Hands()
        let clock = RoomClock { hands.time }
        return (0..<count).map { piece in
            let real = 100 + Double(piece) * 0.05
            hands.time = max(hands.time, arrives(piece, real + 0.05 + latency))
            return (real, clock.began(800, told: told(piece) ? real : nil))
        }
    }

    @Test func aMicrophoneThatNeverGivesATimeIsHeardAfterHalfASecondAndNeverLooksNewer() {
        let pieces = played(400) { $1 }
        #expect(pieces.prefix(10).allSatisfy { $0.said == nil })
        #expect(pieces.dropFirst(12).allSatisfy { piece in piece.said.map { $0 <= piece.real && $0 > piece.real - 1.05 } ?? false })
    }

    @Test func aPieceThatWasHeldUpDoesNotLookNewerHoweverLong() {
        for sleep in [0.4, 2, 20] {
            let pieces = played(1_000) { piece, onTime in piece < 200 ? onTime : max(onTime, 110.15 + sleep) }
            #expect(pieces.dropFirst(12).allSatisfy { piece in piece.said.map { $0 <= piece.real && $0 > piece.real - 1.05 } ?? false }, "\(sleep)")
        }
    }

    @Test func aReaderThatStartsLateIsSureOnlyOnceItHasCaughtUp() {
        let pieces = played(400) { max($1, 103) }
        #expect(pieces.allSatisfy { ($0.said ?? 0) <= $0.real })
        #expect(pieces.last?.said != nil)
    }

    @Test func timesGivenNowAndThenAreTakenAndTheRestIsNeverTooNew() {
        let pieces = played(400, told: { $0 % 7 == 0 }) { piece, onTime in piece % 90 < 40 ? onTime : onTime + 0.7 }
        for (index, piece) in pieces.enumerated() {
            if index % 7 == 0 { #expect(piece.said == piece.real) }
            #expect((piece.said ?? 0) <= piece.real)
        }
        #expect(pieces.filter { $0.said != nil }.count > 350)
    }

    @Test func aTimeLaterThanPossibleIsCutToWhatCanBe() {
        let hands = Hands()
        let clock = RoomClock { hands.time }
        #expect(abs((clock.began(800, told: 500) ?? 0) - 99.95) < 0.000_001)
    }

    @Test func soundThatWasLostOnlyMakesTheRestLookOlderForAWhile() {
        let hands = Hands()
        let clock = RoomClock { hands.time }
        var said: [(real: Double, said: Double?)] = []
        for piece in 0..<800 {
            let real = 100 + Double(piece) * 0.05 + (piece < 300 ? 0 : 5)
            hands.time = real + 0.15
            said.append((real, clock.began(800, told: nil)))
        }
        #expect(said.allSatisfy { ($0.said ?? 0) <= $0.real })
        #expect(said.suffix(200).allSatisfy { ($0.said ?? 0) > $0.real - 1.05 })
    }

    @Test(arguments: [0.15, 0.6, 0.95])
    func whatWasSaidWhileMutedStaysOutOnAMicrophoneThatNeverGivesATime(onItsWay: Double) {
        let hands = Hands()
        let clock = RoomClock { hands.time }
        let caller = Caller()
        let sound = CallSound(toCaller: { caller.heard += $0 }, now: { hands.time })
        sound.sendsRoom = true
        for piece in 0..<800 {
            let real = 100 + Double(piece) * 0.05
            if piece == 200 { sound.sendsRoom = false }
            hands.time = max(hands.time, piece < 380 ? real + onItsWay : max(real + onItsWay, 123))
            if piece == 380 {
                hands.time = 120
                sound.sendsRoom = true
                hands.time = 123
            }
            let isMuted = (110..<120).contains(real)
            sound.sendRoom(RecordedChunk(samples: [Float](repeating: isMuted ? 0.5 : 0.25, count: 800), began: clock.began(800, told: nil)))
        }
        #expect(!caller.heard.contains(0.5))
        #expect(caller.heard.count > 500 * 800)
    }

    private final class Caller: @unchecked Sendable { var heard: [Float] = [] }
}
