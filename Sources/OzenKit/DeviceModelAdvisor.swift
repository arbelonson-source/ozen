import Foundation

public enum ModelFit: Int, Codable, Sendable, Comparable {
    case tooSlow, aLittleBehind, keepsUp

    public static func < (lhs: ModelFit, rhs: ModelFit) -> Bool { lhs.rawValue < rhs.rawValue }
}

public struct LivePassMeasurement: Codable, Equatable, Sendable {
    public var variant: String
    public var averageSeconds: Double
    public var passes: Int
    public var fitEligible: Bool?
    public var lowPower: Bool = false

    private enum CodingKeys: String, CodingKey { case variant, averageSeconds, passes, fitEligible, lowPower }

    public init(variant: String, averageSeconds: Double, passes: Int, fitEligible: Bool? = nil, lowPower: Bool = false) {
        self.variant = variant
        self.averageSeconds = averageSeconds
        self.passes = passes
        self.fitEligible = fitEligible
        self.lowPower = lowPower
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        variant = try container.decode(String.self, forKey: .variant)
        averageSeconds = try container.decode(Double.self, forKey: .averageSeconds)
        passes = try container.decode(Int.self, forKey: .passes)
        fitEligible = try container.decodeIfPresent(Bool.self, forKey: .fitEligible)
        lowPower = (try? container.decodeIfPresent(Bool.self, forKey: .lowPower)) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(variant, forKey: .variant)
        try container.encode(averageSeconds, forKey: .averageSeconds)
        try container.encode(passes, forKey: .passes)
        try container.encodeIfPresent(fitEligible, forKey: .fitEligible)
        if lowPower { try container.encode(true, forKey: .lowPower) }
    }
}

public struct DeviceModelCheck: Codable, Equatable, Sendable {
    public var deviceName: String
    public var supported: [String]
    public var measurement: LivePassMeasurement?
    public var checkedAt: Double
    public var memoryBytes: Int64?

    public init(deviceName: String, supported: [String], measurement: LivePassMeasurement? = nil, checkedAt: Double = 0, memoryBytes: Int64? = nil) {
        self.deviceName = deviceName
        self.supported = supported
        self.measurement = measurement
        self.checkedAt = checkedAt
        self.memoryBytes = memoryBytes
    }
}

public enum DeviceModelAdvisor {
    public static let minimumMeasuredPasses = 5

    /// The saved check, when it was made on this phone. A settings file
    /// restored from another phone brings that phone's list of models and
    /// its speed, which say nothing about this one.
    public static func check(_ saved: DeviceModelCheck?, onDevice deviceName: String) -> DeviceModelCheck? {
        guard let saved, saved.deviceName == deviceName else { return nil }
        return saved
    }

    public static func timingToKeep(from saved: DeviceModelCheck?, onDevice deviceName: String) -> LivePassMeasurement? {
        guard let saved, saved.deviceName == deviceName else { return nil }
        return saved.measurement
    }

    public static func withMemory(_ saved: DeviceModelCheck?, onDevice deviceName: String, memoryBytes: Int64) -> DeviceModelCheck? {
        guard var check = saved, check.deviceName == deviceName, check.memoryBytes == nil else { return nil }
        check.memoryBytes = memoryBytes
        return check
    }

    static func listName(for option: WhisperModelOption) -> String? {
        switch option.variant {
        case "medium": return nil
        case "small_216MB": return "openai_whisper-small"
        case "ozen-turbo-hebrew-a3-8bit", "ivrit-large-v3-turbo-8bit": return "openai_whisper-large-v3-v20240930_626MB"
        default: return option.folderName
        }
    }

    /// Below this much memory a device gets nothing above Base. WhisperKit's
    /// own table gives every 3 GB device it names (iPhone XR, iPhone SE 2nd
    /// generation, iPad 9th generation) only Tiny and Base, but it doesn't
    /// name the A12 and A10 iPads with 3 GB (iPad Air 3rd generation, iPad
    /// mini 5th generation, iPad 7th and 8th generation), and for a device it
    /// doesn't name it lists every model. Those were recommended the 819 MB
    /// Hebrew model, where iOS ends an app at about 1.5 GB (Apple developer
    /// forums, thread 826949). A 3 GB device reports at most 3 GiB
    /// (3.22 GB); a 4 GB one keeps well over 3.5 GB after what iOS holds back.
    public static let smallMemoryBytes: Int64 = 3_500_000_000
    static let smallMemoryList: Set<String> = ["openai_whisper-tiny", "openai_whisper-base"]

    public static func fitsMemory(_ option: WhisperModelOption, memoryBytes: Int64?) -> Bool {
        guard let memoryBytes, memoryBytes < smallMemoryBytes else { return true }
        return listName(for: option).map(smallMemoryList.contains) ?? false
    }

    /// The 0.7 s pause can elapse during a preview. With one preview in
    /// flight when speech stops and an equally long final pass, estimate
    /// max(0.7, pass) + pass. Two 1.5 s passes leave about three seconds
    /// to the finished line. Low Power Mode keeps its earlier limits.
    public static func measuredFit(averageSeconds: Double, lowPower: Bool = false) -> ModelFit {
        let limit = lowPower ? InferenceCadence.baseSeconds : 1.5
        if averageSeconds <= limit { return .keepsUp }
        if averageSeconds <= limit * 2 { return .aLittleBehind }
        return .tooSlow
    }

    public static func fit(of option: WhisperModelOption, on check: DeviceModelCheck) -> ModelFit {
        guard option.speed > 1, let name = listName(for: option), check.supported.contains(name),
              fitsMemory(option, memoryBytes: check.memoryBytes)
        else { return .tooSlow }
        guard let measurement = check.measurement, measurement.passes >= minimumMeasuredPasses,
              let measured = WhisperModelCatalog.option(for: measurement.variant)
        else { return .keepsUp }
        let timed = measuredFit(averageSeconds: measurement.averageSeconds, lowPower: measurement.lowPower)
        // A pass just inside the limit on a smaller model says little
        // about a heavier one. Keep the previous margin for that guess.
        if option.speed < measured.speed { return measurement.averageSeconds <= InferenceCadence.baseSeconds ? .keepsUp : .tooSlow }
        if option.speed == measured.speed { return timed }
        return .keepsUp
    }

    public static func warns(about fit: ModelFit) -> Bool { fit != .keepsUp }

    public static func recommendedVariant(for language: UILanguage, on check: DeviceModelCheck?, accuracy: MeasuredAccuracy = .phones) -> String {
        guard let check else { return WhisperModelCatalog.recommendedVariant(for: language) }
        let candidates = WhisperModelCatalog.listed(for: language).filter { language == .hebrew || !$0.isHebrewOnly }
        let writers = candidates.filter { PhoneModelLanguage.writes($0.variant, language: language) }
        if !writers.isEmpty, writers.count < candidates.count {
            if let best = bestThatRuns(writers, for: language, on: check, accuracy: accuracy) ?? lightestHeld(writers, on: check) {
                return best.variant
            }
        }
        if let best = bestThatRuns(candidates, for: language, on: check, accuracy: accuracy) { return best.variant }
        let fastest = candidates.reduce(nil) { (best: WhisperModelOption?, next) in
            guard let best else { return next }
            return next.speed > best.speed ? next : best
        }
        return fastest?.variant ?? WhisperModelCatalog.recommendedVariant(for: language)
    }

    private static func bestThatRuns(
        _ options: [WhisperModelOption], for language: UILanguage, on check: DeviceModelCheck, accuracy: MeasuredAccuracy
    ) -> WhisperModelOption? {
        for wanted in [ModelFit.keepsUp, .aLittleBehind] {
            let ranked = options.filter { fit(of: $0, on: check) == wanted }.enumerated()
                .sorted { ($0.element.hebrewQuality, $0.element.sizeMB, -$0.offset) > ($1.element.hebrewQuality, $1.element.sizeMB, -$1.offset) }
                .map(\.element)
            if let best = accuracy.best(of: ranked, language: language, variant: \.variant) { return best }
        }
        return nil
    }

    private static func lightestHeld(_ options: [WhisperModelOption], on check: DeviceModelCheck) -> WhisperModelOption? {
        guard let small = WhisperModelCatalog.option(for: "small") else { return nil }
        let held = options.filter { option in
            guard option.speed >= small.speed, let name = listName(for: option) else { return false }
            return check.supported.contains(name) && fitsMemory(option, memoryBytes: check.memoryBytes)
        }
        return held.reduce(nil) { (best: WhisperModelOption?, next) in
            guard let best else { return next }
            return (next.speed, next.hebrewQuality, next.sizeMB) > (best.speed, best.hebrewQuality, best.sizeMB) ? next : best
        }
    }

    public static func variantAfterFirstCheck(current: String, language: UILanguage, check: DeviceModelCheck, picked: Bool = false) -> String? {
        guard !picked, current == WhisperModelCatalog.recommendedVariant(for: language) else { return nil }
        let fitted = recommendedVariant(for: language, on: check)
        return fitted == current ? nil : fitted
    }

    public static func ordered(for language: UILanguage, on check: DeviceModelCheck?) -> [WhisperModelOption] {
        let recommended = recommendedVariant(for: language, on: check)
        let all = WhisperModelCatalog.listed(for: language)
        return all.filter { $0.variant == recommended } + all.filter { $0.variant != recommended }
    }
}
