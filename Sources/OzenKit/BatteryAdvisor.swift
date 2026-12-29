import Foundation

public enum BatteryWarning: Sendable, Equatable {
    public static let notificationIdentifier = "battery"

    /// Worth plugging in soon.
    case low(percent: Int)
    /// The phone may switch off before the conversation ends.
    case critical(percent: Int)

    public var percent: Int {
        switch self {
        case .low(let percent), .critical(let percent): return percent
        }
    }

    /// The phone notification for when the app isn't on screen: captions
    /// and the doorbell and name alerts keep running in a pocket, and stop
    /// without a sound when the phone switches off. One identifier, so the
    /// 10% notice replaces the 20% one.
    public var notificationContent: AlertNotificationContent {
        switch self {
        case .low(let percent):
            return AlertNotificationContent(
                identifier: Self.notificationIdentifier,
                title: tr("הסוללה ב־%1%", "Battery at %1%", args: ["\(percent)"]),
                body: tr(
                    "הכתוביות וההתראות ממשיכות, אבל כדאי לחבר את הטלפון למטען.",
                    "Captions and alerts keep running, but it’s worth plugging in."
                ),
                threadIdentifier: "status",
                isUrgent: false
            )
        case .critical(let percent):
            return AlertNotificationContent(
                identifier: Self.notificationIdentifier,
                title: tr("הסוללה ב־%1%", "Battery at %1%", args: ["\(percent)"]),
                body: tr(
                    "הטלפון עלול להיכבות, ואיתו הכתוביות וההתראות. חברו אותו למטען.",
                    "The phone might turn off, and captions and alerts with it. Plug it in."
                ),
                threadIdentifier: "status",
                isUrgent: true
            )
        }
    }
}

/// Decides when to tell the reader the battery is running out.
///
/// Captions keep the microphone, the model and the screen busy for hours,
/// and nobody following a conversation is watching the battery icon. So
/// the app says it once at 20% and once more at 10%. It does not repeat on
/// every percent, stays quiet while charging, and warns again after the
/// phone was charged back up and ran down again (with a margin so a level
/// flickering around the threshold doesn't nag).
public struct BatteryAdvisor: Sendable, Equatable {
    public var lowThreshold: Float
    public var criticalThreshold: Float
    /// How far above a threshold the level must climb to re-arm it.
    public var rearmMargin: Float

    /// Whether the last reading found the phone on a charger.
    public private(set) var isPluggedIn = false
    /// A warning left in the notification list is stale once the phone is charging.
    public var shouldWithdraw: Bool { isPluggedIn }

    private var warnedLow = false
    private var warnedCritical = false
    private var dismissed = false
    private var current: BatteryWarning?
    public private(set) var warningCount = 0

    public func banner(watching: Bool) -> BatteryWarning? {
        watching && !dismissed ? current : nil
    }

    public mutating func dismiss() {
        dismissed = true
    }

    public init(lowThreshold: Float = 0.20, criticalThreshold: Float = 0.10, rearmMargin: Float = 0.05) {
        self.lowThreshold = lowThreshold
        self.criticalThreshold = criticalThreshold
        self.rearmMargin = rearmMargin
    }

    /// Whether battery readings count in `phase`: from asking for captions
    /// until they are stopped or paused. A failure counts too: captions
    /// retrying, or the microphone kept on for sounds alone, run the
    /// battery down, and the moment between two attempts took the warning
    /// down, never to come back once given. A refused microphone permission
    /// is the exception: nothing runs and nothing retries until the person
    /// changes it in Settings.
    public static func watches(_ phase: PipelinePhase, soundsOnly: Bool = false) -> Bool {
        switch phase {
        case .idle, .paused: return soundsOnly
        case .requestingMicrophonePermission, .preparingEngine, .startingAudio, .listening: return true
        case .failed(let failure): return failure.kind != .microphonePermissionDenied
        }
    }

    /// Feed every battery reading. `level` is 0...1, or nil / negative
    /// when unknown (the simulator reports -1). Returns a warning at most
    /// once per threshold per discharge.
    public mutating func update(level: Float?, isPluggedIn: Bool) -> BatteryWarning? {
        self.isPluggedIn = isPluggedIn
        current = nil
        guard let level, level >= 0 else { return nil }
        if level > lowThreshold + rearmMargin { warnedLow = false }
        if level > criticalThreshold + rearmMargin { warnedCritical = false }
        let critical = level <= criticalThreshold
        guard !isPluggedIn, critical || level <= lowThreshold else { return nil }

        let percent = Int((level * 100).rounded())
        current = critical ? .critical(percent: percent) : .low(percent: percent)
        let alreadyWarned = critical ? warnedCritical : warnedLow
        guard !alreadyWarned else { return nil }
        if critical { warnedCritical = true }
        warnedLow = true
        dismissed = false
        warningCount += 1
        return current
    }
}
