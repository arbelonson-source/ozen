import Foundation

public struct MeasuredModel: Equatable, Sendable {
    public let language: UILanguage
    public let model: String
    public let wordsWrong: Double
    public let source: String

    public init(language: UILanguage, model: String, wordsWrong: Double, source: String) {
        self.language = language
        self.model = model
        self.wordsWrong = wordsWrong
        self.source = source
    }
}

public struct MeasuredAccuracy: Sendable {
    public let entries: [MeasuredModel]

    public init(_ entries: [MeasuredModel]) {
        self.entries = entries
    }

    public static let sameWithinPoints = 1.0

    public static func family(of variant: String) -> String {
        if variant.hasPrefix("ozen-") { return "ozen-hebrew" }
        if variant.hasPrefix("ivrit-") { return "ivrit-hebrew" }
        if variant.hasPrefix("large-v3-v20240930") { return "turbo" }
        if variant == "small" || variant.hasPrefix("small_") { return "small" }
        return variant
    }

    public func wordsWrong(_ variant: String, language: UILanguage) -> Double? {
        entries.first { $0.language == language && $0.model == Self.family(of: variant) }?.wordsWrong
    }

    public func best<Model>(of todaysOrder: [Model], language: UILanguage, variant: (Model) -> String) -> Model? {
        guard let first = todaysOrder.first else { return nil }
        guard wordsWrong(variant(first), language: language) != nil else { return first }
        let measured = todaysOrder.compactMap { model in
            wordsWrong(variant(model), language: language).map { (model: model, wrong: $0) }
        }
        guard let least = measured.map(\.wrong).min() else { return first }
        return measured.first { $0.wrong <= least + Self.sameWithinPoints }?.model
    }

    private static let languagesDoc = "docs/android-wer-fleurs-languages.md"
    private static let hebrewDoc = "docs/android-wer-fleurs.md"

    public static let phones = MeasuredAccuracy([
        MeasuredModel(language: .arabic, model: "turbo", wordsWrong: 17.1, source: languagesDoc),
        MeasuredModel(language: .arabic, model: "small", wordsWrong: 28.3, source: languagesDoc),
        MeasuredModel(language: .arabic, model: "base", wordsWrong: 51.9, source: languagesDoc),
        MeasuredModel(language: .hindi, model: "turbo", wordsWrong: 50.4, source: languagesDoc),
        MeasuredModel(language: .hindi, model: "small", wordsWrong: 79.3, source: languagesDoc),
        MeasuredModel(language: .hindi, model: "base", wordsWrong: 103.6, source: languagesDoc),
        MeasuredModel(language: .hebrew, model: "ozen-hebrew", wordsWrong: 22.8, source: hebrewDoc),
        MeasuredModel(language: .hebrew, model: "ivrit-hebrew", wordsWrong: 22.4, source: hebrewDoc),
        MeasuredModel(language: .hebrew, model: "small", wordsWrong: 56.2, source: hebrewDoc),
    ])
}
