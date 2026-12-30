import Testing
@testable import OzenKit
import Foundation

@Suite("AudioFanOut")
struct AudioFanOutTests {
    @Test("every output receives every chunk, in order, independently")
    func allOutputsGetEverything() async {
        let (source, continuation) = AsyncStream<[Float]>.makeStream()
        let fan = AudioFanOut(source: source, count: 3)

        continuation.yield([1])
        continuation.yield([2, 2])
        continuation.yield([3, 3, 3])
        continuation.finish()

        for output in fan.outputs {
            var received: [[Float]] = []
            for await chunk in output {
                received.append(chunk)
            }
            #expect(received == [[1], [2, 2], [3, 3, 3]])
        }
    }

    @Test("a glitched sample, NaN or infinite, reaches every output as silence; the rest of the chunk is untouched")
    func glitchedSamplesBecomeSilence() async {
        let (source, continuation) = AsyncStream<[Float]>.makeStream()
        let glitches = GlitchCount()
        let fan = AudioFanOut(source: source, count: 2) { glitches.add() }

        continuation.yield([0.5, .nan, -0.25])
        continuation.yield([.infinity, 0.125, -.infinity])
        continuation.yield([0.75])
        continuation.finish()

        for output in fan.outputs {
            var received: [[Float]] = []
            for await chunk in output {
                received.append(chunk)
            }
            #expect(received == [[0.5, 0, -0.25], [0, 0.125, 0], [0.75]])
        }
        #expect(glitches.value == 2)
    }

    final class GlitchCount: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var value: Int { lock.withLock { count } }
        func add() { lock.withLock { count += 1 } }
    }

    @Test("a slow consumer does not lose chunks while the fast one races ahead")
    func slowConsumerKeepsEverything() async {
        let (source, continuation) = AsyncStream<[Float]>.makeStream()
        let fan = AudioFanOut(source: source, count: 2)
        for i in 0..<50 {
            continuation.yield([Float(i)])
        }
        continuation.finish()

        var fastCount = 0
        for await _ in fan.outputs[0] { fastCount += 1 }
        #expect(fastCount == 50)

        var slowSum: Float = 0
        for await chunk in fan.outputs[1] {
            try? await Task.sleep(for: .microseconds(50))
            slowSum += chunk[0]
        }
        #expect(slowSum == Float((0..<50).reduce(0, +)))
    }

    @Test("an output nobody reads keeps only the newest audio, so it can't grow without end")
    func abandonedOutputIsBounded() async {
        let (source, continuation) = AsyncStream<[Float]>.makeStream()
        let fan = AudioFanOut(source: source, count: 2, bufferLimit: 10)
        for i in 0..<25 {
            continuation.yield([Float(i)])
        }
        continuation.finish()

        // Draining the first output waits for every chunk to have been
        // handed to both.
        for await _ in fan.outputs[0] {}

        var abandoned: [Float] = []
        for await chunk in fan.outputs[1] { abandoned.append(chunk[0]) }
        #expect(abandoned == (15..<25).map(Float.init))
    }

    @Test("Clear before listening counts overflow and keeps the next chunk on every output")
    func clearBeforeListening() async throws {
        let (source, input) = AsyncStream<[Float]>.makeStream()
        defer { input.finish() }
        let fan = AudioFanOut(source: source, count: 3, bufferLimit: 2)
        input.yield([1, 1, 1])
        input.yield([2])
        input.yield([3, 3])
        try #require(await eventually { fan.delivered == 3 && fan.engineSamples.value == 3 })

        #expect(fan.discardBeforeListening() == 6)
        #expect(fan.delivered == 0)
        #expect(fan.engineSamples.value == 0)
        input.yield([4, 4, 4, 4])
        input.finish()
        for output in fan.outputs {
            var chunks: [[Float]] = []
            for await chunk in output { chunks.append(chunk) }
            #expect(chunks == [[4, 4, 4, 4]])
        }
        #expect(fan.delivered == 1)
        #expect(fan.engineSamples.value == 4)
    }

    @Test("cancelling ends every output while the source is still open")
    func cancelEndsOutputs() async {
        let (source, input) = AsyncStream<[Float]>.makeStream()
        defer { input.finish() }
        let fan = AudioFanOut(source: source, count: 2)
        fan.cancel()
        let ended = await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                for output in fan.outputs {
                    for await _ in output {}
                }
                return true
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(5))
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        #expect(ended)
    }

    @Test("a count below one still yields a single usable output")
    func minimumOneOutput() {
        let (source, _) = AsyncStream<[Float]>.makeStream()
        #expect(AudioFanOut(source: source, count: 0).outputs.count == 1)
    }
}
