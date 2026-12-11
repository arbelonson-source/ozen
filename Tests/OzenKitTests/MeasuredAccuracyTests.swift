import Foundation
import Testing
@testable import OzenKit

@Suite("Recommending a phone model from measured words wrong")
struct MeasuredAccuracyTests {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private let byHand = MeasuredAccuracy([])
    private let all = ["openai_whisper-tiny", "openai_whisper-base", "openai_whisper-small",
                       "openai_whisper-large-v3-v20240930_626MB", "openai_whisper-large-v3-v20240930",
                       "openai_whisper-large-v3_947MB", "openai_whisper-large-v3"]

    private struct Shared: Decodable {
        struct Row: Decodable {
            let language: UILanguage
            let model: String
            let wordsWrong: Double
            let source: String
        }
        let measured: [Row]
    }

    private var checks: [DeviceModelCheck] {
        let timings: [LivePassMeasurement?] = [nil] + ["tiny", "base", "small", "large-v3-v20240930_626MB"].flatMap { variant in
            [0.5, 1.5, 2.5, 5.0].map { LivePassMeasurement(variant: variant, averageSeconds: $0, passes: 9) }
        }
        return [all, Array(all.prefix(3)), Array(all.prefix(2)), []].flatMap { supported in
            [nil, Int64(3_000_000_000), 8_000_000_000].flatMap { memory in
                timings.map { DeviceModelCheck(deviceName: "test", supported: supported, measurement: $0, memoryBytes: memory) }
            }
        }
    }

    @Test("the table is the one Android has too, and each number is in the document it cites")
    func matchesSharedTable() throws {
        let data = try Data(contentsOf: Self.root.appendingPathComponent("Tests/Fixtures/logic/measured-words-wrong.json"))
        let shared = try JSONDecoder().decode(Shared.self, from: data).measured
        #expect(shared.map { MeasuredModel(language: $0.language, model: $0.model, wordsWrong: $0.wordsWrong, source: $0.source) }
            == MeasuredAccuracy.phones.entries)
        for row in shared {
            let doc = try String(contentsOf: Self.root.appendingPathComponent(row.source), encoding: .utf8)
            #expect(doc.contains("\(row.wordsWrong)%"), "\(row)")
        }
    }

    @Test("on today's measurements no iPhone is recommended a different model than by the hand-set ranks")
    func nothingChangesToday() {
        for language in UILanguage.allCases {
            for check in checks {
                #expect(DeviceModelAdvisor.recommendedVariant(for: language, on: check)
                    == DeviceModelAdvisor.recommendedVariant(for: language, on: check, accuracy: byHand), "\(language) \(check)")
            }
        }
    }

    @Test("a model measured clearly better than a higher ranked one is recommended")
    func measurementWins() {
        let measured = MeasuredAccuracy([
            MeasuredModel(language: .english, model: "turbo", wordsWrong: 20, source: "test"),
            MeasuredModel(language: .english, model: "small", wordsWrong: 10, source: "test"),
        ])
        let phone = DeviceModelCheck(deviceName: "test", supported: all, memoryBytes: 8_000_000_000)
        #expect(DeviceModelAdvisor.recommendedVariant(for: .english, on: phone, accuracy: byHand) == "large-v3-v20240930")
        #expect(DeviceModelAdvisor.recommendedVariant(for: .english, on: phone, accuracy: measured) == "small")
        #expect(DeviceModelAdvisor.recommendedVariant(for: .french, on: phone, accuracy: measured) == "large-v3-v20240930")
    }

    @Test("a difference of a point or less keeps today's pick, so ivrit.ai's 22.4 does not replace Ozen's 22.8")
    func nearTie() {
        let phone = DeviceModelCheck(deviceName: "test", supported: all, memoryBytes: 8_000_000_000)
        #expect(DeviceModelAdvisor.recommendedVariant(for: .hebrew, on: phone) == "ozen-turbo-hebrew-a3-8bit")
        func hebrew(_ ivrit: Double) -> MeasuredAccuracy {
            MeasuredAccuracy([
                MeasuredModel(language: .hebrew, model: "ozen-hebrew", wordsWrong: 22.8, source: "test"),
                MeasuredModel(language: .hebrew, model: "ivrit-hebrew", wordsWrong: ivrit, source: "test"),
            ])
        }
        #expect(DeviceModelAdvisor.recommendedVariant(for: .hebrew, on: phone, accuracy: hebrew(21.8)) == "ozen-turbo-hebrew-a3-8bit")
        #expect(DeviceModelAdvisor.recommendedVariant(for: .hebrew, on: phone, accuracy: hebrew(21.7)) == "ivrit-large-v3-turbo-8bit")
    }
}
