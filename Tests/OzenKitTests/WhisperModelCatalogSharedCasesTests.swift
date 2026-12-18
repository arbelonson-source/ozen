import Foundation
import Testing
@testable import OzenKit

@Suite("Whisper model catalog shared cases")
struct WhisperModelCatalogSharedCasesTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/whisper-model-catalog.json")

    private static func manifestResult(_ raw: String) -> [String: Any] {
        do {
            let manifest = try ReleaseModelManifest.parse(Data(raw.utf8))
            return ["ok": ["totalBytes": manifest.totalBytes, "paths": manifest.files.map(\.path)] as [String: Any]]
        } catch let failure as ReleaseModelManifest.ParseFailure {
            switch failure {
            case .notJSON: return ["error": "notJSON"]
            case .noFiles: return ["error": "noFiles"]
            case .badPath(let value): return ["error": "badPath:" + value]
            case .badSize(let value): return ["error": "badSize:" + value]
            case .badChecksum(let value): return ["error": "badChecksum:" + value]
            case .duplicate(let value): return ["error": "duplicate:" + value]
            }
        } catch {
            return ["error": "other"]
        }
    }

    @Test("every case in the shared table gives the same answer on this platform")
    func sharedTable() throws {
        let table = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.file)) as! [String: Any]
        let cases = table["cases"] as! [[String: Any]]
        for item in cases {
            let kind = item["kind"] as! String
            let input = item["input"] as? String ?? ""
            let label = "\(kind) \(input)"
            let language = UILanguage(rawValue: input)
            switch kind {
            case "option":
                let option = try #require(WhisperModelCatalog.option(for: input), "\(label)")
                let expected = item["expected"] as! [String: Any]
                var tag: String?
                if case .ozenRelease(let value) = option.source { tag = value }
                #expect(option.englishName == expected["name"] as! String, "\(label) name")
                #expect(option.sizeMB == expected["sizeMB"] as! Int, "\(label) sizeMB")
                #expect(option.installMegabytes == expected["installMegabytes"] as! Int, "\(label) install")
                #expect(option.hebrewQuality == expected["hebrewQuality"] as! Int, "\(label) quality")
                #expect(option.speed == expected["speed"] as! Int, "\(label) speed")
                #expect(option.note == expected["note"] as! String, "\(label) note")
                #expect(option.isRecommended == expected["isRecommended"] as! Bool, "\(label) recommended")
                #expect(option.isHebrewOnly == expected["isHebrewOnly"] as! Bool, "\(label) hebrew only")
                #expect(tag == expected["releaseTag"] as? String, "\(label) tag")
                #expect(option.folderName == expected["folderName"] as! String, "\(label) folder")
            case "listed":
                #expect(WhisperModelCatalog.listed(for: language!).map(\.variant) == item["expected"] as! [String], "\(label)")
            case "recommended":
                #expect(WhisperModelCatalog.recommendedVariant(for: language!) == item["expected"] as! String, "\(label)")
            case "writes":
                for (name, value) in item["expected"] as! [String: Bool] {
                    #expect(PhoneModelLanguage.writes(input, language: UILanguage(rawValue: name)!) == value, "\(label) \(name)")
                }
            case "modelNote":
                let variant = item["variant"] as! String
                for name in ["english", "hebrew"] {
                    let actual = Localization.$override.withValue(UILanguage(rawValue: name)!) { PhoneModelLanguage.note(for: variant, language: language!) }
                    let expected = (item["expected"] as? [String: String])?[name]
                    #expect(actual == expected, "\(label) \(variant) in \(name)")
                }
            case "keepModelTitle":
                let variant = item["variant"] as! String
                for (name, wanted) in item["expected"] as! [String: String] {
                    let actual = Localization.$override.withValue(UILanguage(rawValue: name)!) { PhoneModelLanguage.keepModelTitle(for: variant, language: language!) }
                    #expect(actual == wanted, "\(label) \(variant) in \(name)")
                }
            case "anyModelWrites":
                #expect(PhoneModelLanguage.anyModelWrites(language!) == item["expected"] as! Bool, "\(label)")
            case "folderName":
                #expect(WhisperModelCatalog.folderName(for: input) == item["expected"] as! String, "\(label)")
            case "variantFromFolder":
                #expect(WhisperModelCatalog.variant(fromFolderName: input) == item["expected"] as? String, "\(label)")
            case "improvesHebrew":
                #expect(WhisperModelCatalog.recommendedImproves(on: input) == item["expected"] as! Bool, "\(label)")
            case "improvesOther":
                #expect(WhisperModelCatalog.recommendedImproves(on: item["variant"] as! String, for: language!) == item["expected"] as! Bool, "\(label) \(item["variant"] ?? "")")
            case "manifest":
                let actual = Self.manifestResult(input)
                let expected = item["expected"] as! [String: Any]
                if let wanted = expected["error"] as? String {
                    #expect(actual["error"] as? String == wanted, "\(label)")
                } else {
                    let ok = actual["ok"] as? [String: Any]
                    let wanted = expected["ok"] as! [String: Any]
                    #expect(ok?["totalBytes"] as? Int64 == (wanted["totalBytes"] as! NSNumber).int64Value, "\(label)")
                    #expect(ok?["paths"] as? [String] == wanted["paths"] as? [String], "\(label)")
                }
            case "assetUrl":
                let url = ReleaseModelURLs.asset(repository: item["repository"] as! String, tag: item["tag"] as! String, name: input)
                #expect(url.absoluteString == item["expected"] as! String, "\(label)")
            case "plan":
                let files = (item["files"] as! [[Any]]).map { ReleaseModelFile(path: $0[0] as! String, asset: $0[0] as! String, size: ($0[1] as! NSNumber).int64Value, sha256: String(repeating: "a", count: 64)) }
                let disk = (item["disk"] as! [String: NSNumber]).mapValues(\.int64Value)
                let steps = ReleaseDownloadPlan.steps(for: ReleaseModelManifest(files: files)) { disk[$0] }
                #expect(steps.map { [$0.file.path, $0.resumeFrom] as [AnyHashable] } == (item["expected"] as! [[Any]]).map { [$0[0] as! String, ($0[1] as! NSNumber).int64Value] as [AnyHashable] }, "plan \(item["files"]!) \(item["disk"]!)")
            default:
                Issue.record("bad case: \(kind)")
            }
        }
        #expect(cases.count > 250)
    }
}
