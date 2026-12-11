public enum PhoneModelLanguage {
    public static func anyModelWrites(_ language: UILanguage) -> Bool { language != .amharic }

    public static func writes(_ variant: String, language: UILanguage) -> Bool {
        anyModelWrites(language)
            && !(language == .hindi && lightFamilies.contains(family(of: variant)))
            && !(language == .arabic && ["tiny", "base"].contains(family(of: variant)))
    }

    private static let lightFamilies: Set<String> = ["tiny", "base", "small"]

    private static func family(of variant: String) -> String {
        String(variant.prefix { $0.isLetter })
    }

    public static func downloadsFirst(_ replacement: String, over current: String, language: UILanguage, isInstalled: (String) -> Bool) -> Bool {
        replacement != current && !writes(current, language: language) && isInstalled(current) && !isInstalled(replacement)
    }

    public static func everyModelNote(for language: UILanguage) -> String? {
        guard !anyModelWrites(language) else { return nil }
        return tr(
            "המודלים שבטלפון עדיין לא כותבים אמהרית כמו שצריך. שירות ענן שתומך באמהרית עשוי להצליח יותר.",
            "Phone models can’t write Amharic well yet. A cloud service that takes Amharic may do better."
        )
    }

    public static func modelPageIntro(for language: UILanguage, usual: String, withoutModels: String) -> String {
        anyModelWrites(language) ? usual : withoutModels
    }

    public static func keepModelTitle(for variant: String, language: UILanguage) -> String {
        writes(variant, language: language)
            ? tr("להישאר עם המודל המומלץ", "Keep the recommended model")
            : tr("לתת לאוזן לבחור את המודל", "Let Ozen choose the model")
    }

    public static func note(for variant: String, language: UILanguage) -> String? {
        guard !writes(variant, language: language) else { return nil }
        return everyModelNote(for: language) ?? (language == .arabic ? arabicNote() : tr(
            "המודל הזה עדיין לא כותב הינדית כמו שצריך. לכתוביות בהינדית כדאי להשתמש במחשב בבית או בענן.",
            "This model can’t write Hindi well yet. For Hindi captions, use your home computer or the cloud."
        ))
    }

    private static func arabicNote() -> String {
        tr(
            "המודל הזה עדיין לא כותב ערבית כמו שצריך. לכתוביות בערבית כדאי להשתמש במודל גדול יותר, במחשב בבית או בענן.",
            "This model can’t write Arabic well yet. For Arabic captions, use a larger model, your home computer or the cloud."
        )
    }
}
