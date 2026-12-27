import Testing
@testable import OzenKit

@Suite("Cloud silence gate")
struct CloudSilenceGateTests {
    private let chunk = 800

    private func feed(_ pieces: inout CloudAudioFrames, seconds: Double, level: Float) -> [[Float]] {
        let count = Int(seconds * Double(CloudSpeechEngine.sampleRate) / Double(chunk))
        var sent: [[Float]] = []
        for index in 0..<count {
            let samples = (0..<chunk).map { level == 0 ? Float(0) : (($0 + index * chunk) % 2 == 0 ? level : -level) }
            sent += pieces.add(samples)
        }
        return sent
    }

    private func total(_ sent: [[Float]]) -> Int { sent.reduce(0) { $0 + $1.count } }

    @Test("a minute of silence sends almost nothing")
    func silence() {
        var pieces = CloudAudioFrames()
        let sent = feed(&pieces, seconds: 60, level: 0.0002)
        #expect(Double(total(sent)) < 0.03 * 60 * Double(CloudSpeechEngine.sampleRate))
        #expect(!sent.isEmpty)
    }

    @Test("speech after a long silence arrives whole with a short lead-in")
    func leadIn() {
        var pieces = CloudAudioFrames()
        _ = feed(&pieces, seconds: 12, level: 0)
        let sent = feed(&pieces, seconds: 1, level: 0.2)
        let loud = sent.flatMap { $0 }.filter { $0 != 0 }.count
        #expect(loud == CloudSpeechEngine.sampleRate)
        let lead = total(sent) - loud
        #expect(lead >= CloudSpeechEngine.sampleRate * 3 / 10)
        #expect(lead <= CloudSpeechEngine.sampleRate * 2)
    }

    @Test("the audio after the speech keeps going long enough for the service to end the sentence")
    func hangover() {
        var pieces = CloudAudioFrames()
        _ = feed(&pieces, seconds: 1, level: 0.2)
        let after = feed(&pieces, seconds: 10, level: 0)
        #expect(total(after) >= 2 * CloudSpeechEngine.sampleRate)
        #expect(Double(total(after)) < 2.5 * Double(CloudSpeechEngine.sampleRate))
    }

    @Test("a pause between two sentences does not clip the second one")
    func secondSentence() {
        var pieces = CloudAudioFrames()
        _ = feed(&pieces, seconds: 1, level: 0.2)
        _ = feed(&pieces, seconds: 8, level: 0)
        let second = feed(&pieces, seconds: 1, level: 0.2)
        #expect(second.flatMap { $0 }.filter { $0 != 0 }.count == CloudSpeechEngine.sampleRate)
    }

    @Test("quiet speech at the level the phone's own detection still hears opens the gate whole")
    func quietSpeech() {
        var pieces = CloudAudioFrames()
        _ = feed(&pieces, seconds: 12, level: 0)
        let sent = feed(&pieces, seconds: 1, level: 0.0012)
        #expect(sent.flatMap { $0 }.filter { $0 != 0 }.count == CloudSpeechEngine.sampleRate)
        #expect(0.0012 >= EnergyVoiceDetector().absoluteThreshold)
    }

    @Test("speech a little under the phone's own detection line still opens the gate")
    func quieterSpeech() {
        var pieces = CloudAudioFrames()
        _ = feed(&pieces, seconds: 12, level: 0)
        let sent = feed(&pieces, seconds: 1, level: 0.0007)
        #expect(sent.flatMap { $0 }.filter { $0 != 0 }.count == CloudSpeechEngine.sampleRate)
    }

    @Test("a word inside a second of mostly silence opens the gate")
    func wordInsideSilence() {
        var pieces = CloudAudioFrames()
        _ = feed(&pieces, seconds: 12, level: 0)
        var chunk = [Float](repeating: 0, count: CloudSpeechEngine.sampleRate)
        for index in 6_000..<8_400 { chunk[index] = index % 2 == 0 ? 0.0012 : -0.0012 }
        let sent = pieces.add(chunk)
        #expect(sent.flatMap { $0 }.filter { $0 != 0 }.count == 2_400)
    }

    @Test("speech that starts in the last few milliseconds still goes with its lead-in")
    func startsInTheRemainder() throws {
        var pieces = CloudAudioFrames()
        _ = feed(&pieces, seconds: 12, level: 0)
        #expect(pieces.add((0..<400).map { $0 % 2 == 0 ? 0.2 : -0.2 }).isEmpty)
        let last = pieces.finish() ?? []
        try #require(last.count >= 800 + CloudSpeechEngine.sampleRate * 3 / 10)
        #expect(last.count <= CloudAudioFrames.longest)
        #expect(last.filter { $0 != 0 }.count == 400)
        #expect(last[last.count - 800] == 0.2)
    }

    @Test("the keepalive and the lead-in keep the order the audio came in")
    func order() {
        var pieces = CloudAudioFrames()
        var sent: [[Float]] = []
        for index in 0...100 { sent += pieces.add([Float](repeating: 0.0001 + Float(index) * 0.000003, count: chunk)) }
        sent += pieces.add((0..<chunk).map { $0 % 2 == 0 ? 0.2 : -0.2 })
        let order = sent.map { abs($0[0]) }
        #expect(order == order.sorted())
        #expect(order.last == 0.2)
    }

    @Test("a quiet end of the conversation drops the silent rest")
    func quietEnd() {
        var pieces = CloudAudioFrames()
        _ = feed(&pieces, seconds: 12, level: 0)
        _ = pieces.add([Float](repeating: 0, count: 300))
        #expect(pieces.finish() == nil)
    }
}
