import Foundation
import Testing
@testable import OzenKit

@Suite("Whisper filter keeps real speech")
struct WhisperFilterKeepsRealSpeechTests {
    private static let lines: [(String, [String])] = [
        ("he", ["תודה", "תודה.", "תודה רבה", "תודה רבה!", "תודה לכם", "שירה", "מוזיקה"]),
        ("en", ["Thank you.", "Thank you", "Thanks.", "Bye.", "Okay.", "You.", "Music", "See you next time."]),
        ("ar", ["شكرا", "شكرا لكم", "شكرا لك", "شكرا جزيلا"]),
        ("de", ["Danke.", "Danke schön", "Vielen Dank.", "Dankeschön", "Bis zum nächsten Mal.", "Musik"]),
        ("es", ["Gracias.", "Muchas gracias.", "Música"]),
        ("fr", ["Merci.", "Merci beaucoup.", "Merci à tous.", "Musique"]),
        ("pt", ["Obrigado.", "Obrigada.", "Muito obrigado.", "Muito obrigada."]),
        ("ru", ["Спасибо.", "Спасибо большое.", "Большое спасибо.", "Музыка"]),
        ("uk", ["Дякую.", "Дуже дякую.", "Дякуємо.", "Музика"]),
        ("zh", ["谢谢。", "谢谢你。", "谢谢大家。", "謝謝。", "音乐"]),
        ("am", ["አመሰግናለሁ።", "እሺ።"]),
        ("hi", ["धन्यवाद।", "ठीक है।"]),
    ]

    private static let signals: [(Float, Float, Float)] = [
        (0.0001, -0.2, 1.0),
        (0.02, -0.35, 1.2),
        (0.15, -0.6, 1.5),
        (0.25, -0.9, 1.8),
    ]

    private static func referenceSentences() throws -> [String] {
        var root = URL(fileURLWithPath: #filePath)
        while !FileManager.default.fileExists(atPath: root.appendingPathComponent("scripts/model-release/clips/refs.jsonl").path) {
            let parent = root.deletingLastPathComponent()
            if parent.path == root.path {
                throw CocoaError(.fileNoSuchFile)
            }
            root = parent
        }
        let refs = try String(contentsOf: root.appendingPathComponent("scripts/model-release/clips/refs.jsonl"), encoding: .utf8)
            .split(separator: "\n")
            .compactMap { line -> String? in
                let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
                return object?["ref"] as? String
            }
        let folder = root.appendingPathComponent("scripts/device-test-reading")
        let reading = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.hasSuffix(".txt") }
            .map { try String(contentsOf: folder.appendingPathComponent($0), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) }
        return refs + reading
    }

    @Test("short everyday lines said by a person are kept in every language")
    func shortLinesKept() {
        var failures: [String] = []
        for (language, list) in Self.lines {
            let filter = WhisperResultFilter().forSpeech(in: language)
            for line in list {
                for (noSpeech, logprob, compression) in Self.signals {
                    let kept = filter.acceptedText(from: [WhisperSegmentSummary(text: " \(line)", noSpeechProb: noSpeech, avgLogprob: logprob, compressionRatio: compression)])
                    if kept != line { failures.append("\(language) '\(line)' noSpeech=\(noSpeech) logprob=\(logprob) -> '\(kept)'") }
                }
            }
        }
        #expect(failures == [])
    }

    @Test("the same lines survive a whole pass when the voice check heard speech")
    func wholePassKept() {
        var failures: [String] = []
        for (language, list) in Self.lines {
            let filter = WhisperResultFilter().forSpeech(in: language)
            for line in list {
                for voiced in [2, 3, 8] {
                    let pass = filter.passText(from: [WhisperSegmentSummary(text: " \(line)", noSpeechProb: 0.02, avgLogprob: -0.3, compressionRatio: 1.1)], voicedChunks: voiced)
                    if pass.text != line { failures.append("\(language) '\(line)' voiced=\(voiced) -> '\(pass.text)'") }
                }
            }
        }
        #expect(failures == [])
    }

    @Test("reference sentences and the reading text are kept with speech signals in every language filter")
    func referenceSentencesKept() throws {
        let sentences = try Self.referenceSentences()
        #expect(sentences.count >= 6)
        var failures: [String] = []
        for (language, _) in Self.lines {
            let filter = WhisperResultFilter().forSpeech(in: language)
            for sentence in sentences {
                for (noSpeech, logprob, compression) in Self.signals {
                    let kept = filter.acceptedText(from: [WhisperSegmentSummary(text: " \(sentence)", noSpeechProb: noSpeech, avgLogprob: logprob, compressionRatio: compression)])
                    let expected = sentence.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
                    if kept != expected { failures.append("\(language) '\(sentence.prefix(30))' noSpeech=\(noSpeech) logprob=\(logprob) -> '\(kept.prefix(60))'") }
                }
            }
        }
        #expect(failures == [])
    }
}
