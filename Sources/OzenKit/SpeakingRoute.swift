import Foundation

public struct SpeakingOutput: Equatable, Sendable {
    public enum Kind: Sendable, CaseIterable {
        case phoneSpeaker, earpiece, bluetooth, hearingAid, wired, car, other
    }

    public let kind: Kind
    public let name: String

    public init(kind: Kind, name: String) {
        self.kind = kind
        self.name = name
    }
}

public enum SpeakingRoute {
    public static func notice(outputs: [SpeakingOutput]) -> String? {
        guard !outputs.isEmpty else { return nil }
        let external = outputs.filter { $0.kind != .phoneSpeaker && $0.kind != .earpiece }
        guard outputs.count == external.count, let first = external.first else { return nil }
        let name = first.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let device = name.isEmpty ? tr("אוזניות", "headphones") : name
        return tr("התשובות מושמעות דרך %1, ולכן ייתכן שהאדם שמולכם לא ישמע אותן.", "Replies are playing through %1, so the other person may not hear them.", args: ["\(device)"])
    }

    public static var speakerButton: String {
        tr("שימוש ברמקול של הטלפון", "Use the phone’s speaker")
    }

    public static func speakerControl(pending: Bool) -> (label: String, hint: String) {
        guard pending else { return (speakerButton, "") }
        return (
            tr("הרמקול של הטלפון נבחר להקראת התשובה הבאה", "Phone speaker requested for the next spoken reply"),
            tr("הקשה כפולה נוספת תבטל את הבחירה.", "Double-tap again to cancel this choice.")
        )
    }

    public static var speakerChosenAnnouncement: String {
        tr("התשובות יושמעו ברמקול של הטלפון", "Replies will play on the phone’s speaker")
    }

    public static var cannotChooseHint: String {
        tr("כדי לתקן, נתקו את האוזניות או מכשיר השמיעה.", "To fix this, disconnect the headset or hearing aid.")
    }
}

@MainActor
public final class ReplySpeakerOverride {
    public enum Port: Equatable, Sendable { case speaker, system }

    public var requested: Bool { chosenFor != nil }
    public var pending: Bool { accepted != nil }

    public func cancelPendingChoice() {
        guard pending else { return }
        chosenFor = nil
        accepted = nil
    }

    private var chosenFor: Set<String>?
    public var isOverriding: Bool { generation != nil && applied }

    private var generation: Int?
    private var applied = false
    private var accepted: (@MainActor () -> Void)?
    private let change: @MainActor (Port) -> Bool

    public init(change: @escaping @MainActor (Port) -> Bool) {
        self.change = change
    }

    public func choose(outputs: Set<String>, whenAccepted: @escaping @MainActor () -> Void) {
        chosenFor = outputs
        accepted = whenAccepted
        if generation != nil { apply() }
    }

    public func begin(generation: Int) {
        self.generation = generation
        if requested { apply() } else { restore() }
    }

    public func end(generation: Int) {
        guard self.generation == generation else { return }
        self.generation = nil
        restore()
    }

    public func restoreIfIdle() {
        if generation == nil { restore() }
    }

    public func routeChanged(devicesChanged: Bool, outputs: Set<String>, onSpeaker: Bool) {
        guard requested || applied else { return }
        // A change made in the route picker may leave the same hardware attached.
        let moved = !outputs.isEmpty && (applied ? !onSpeaker : outputs != chosenFor)
        guard devicesChanged || moved else { return }
        chosenFor = nil
        accepted = nil
        if onSpeaker { restore() } else { applied = false }
    }

    private func apply() {
        guard applied || change(.speaker) else {
            chosenFor = nil
            accepted = nil
            return
        }
        applied = true
        guard requested else { return restore() }
        let announce = accepted
        accepted = nil
        announce?()
    }

    private func restore() {
        guard applied else { return }
        applied = false
        if !change(.system) { applied = true }
    }
}
