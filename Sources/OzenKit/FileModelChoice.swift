import Foundation

public enum FileModelChoice {
    public static func installed(for language: UILanguage, variants: Set<String>) -> [WhisperModelOption] {
        ranked(WhisperModelCatalog.options.filter { variants.contains($0.variant) && (language == .hebrew || !$0.isHebrewOnly) })
    }

    public static func pick(for language: UILanguage, installedVariants: Set<String>) -> WhisperModelOption? {
        installed(for: language, variants: installedVariants).first
    }

    public static func installed(for language: UILanguage, variants: Set<String>, memoryBytes: Int64?) -> [WhisperModelOption] {
        installed(for: language, variants: variants).filter { DeviceModelAdvisor.fitsMemory($0, memoryBytes: memoryBytes) }
    }

    public static func pick(for language: UILanguage, installedVariants: Set<String>, memoryBytes: Int64?) -> WhisperModelOption? {
        installed(for: language, variants: installedVariants, memoryBytes: memoryBytes).first
    }

    public static func variant(for language: UILanguage, installedVariants: Set<String>) -> String {
        pick(for: language, installedVariants: installedVariants)?.variant ?? WhisperModelCatalog.recommendedVariant(for: language)
    }

    public static func toDownload(for language: UILanguage) -> WhisperModelOption {
        WhisperModelCatalog.option(for: WhisperModelCatalog.recommendedVariant(for: language)) ?? WhisperModelCatalog.options[0]
    }

    public static func toDownload(for language: UILanguage, on check: DeviceModelCheck?, memoryBytes: Int64?) -> WhisperModelOption {
        let memory = memoryBytes ?? check?.memoryBytes
        let wanted = DeviceModelAdvisor.recommendedVariant(for: language, on: check)
        if let option = WhisperModelCatalog.option(for: wanted), DeviceModelAdvisor.fitsMemory(option, memoryBytes: memory) { return option }
        let fitting = WhisperModelCatalog.listed(for: language)
            .filter { language == .hebrew || !$0.isHebrewOnly }
            .filter { $0.speed > 1 && DeviceModelAdvisor.fitsMemory($0, memoryBytes: memory) }
        let best = fitting.reduce(nil) { (best: WhisperModelOption?, next) in
            guard let best else { return next }
            return (next.hebrewQuality, next.sizeMB) > (best.hebrewQuality, best.sizeMB) ? next : best
        }
        return best ?? toDownload(for: language)
    }

    static func ranked(_ options: [WhisperModelOption]) -> [WhisperModelOption] {
        options.enumerated().sorted { left, right in
            let (a, b) = (left.element, right.element)
            if (a.speed > 1) != (b.speed > 1) { return a.speed > 1 }
            if a.hebrewQuality != b.hebrewQuality { return a.hebrewQuality > b.hebrewQuality }
            if a.speed != b.speed { return a.speed > b.speed }
            return left.offset < right.offset
        }
        .map(\.element)
    }
}
