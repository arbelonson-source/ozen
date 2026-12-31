import Foundation

@MainActor
public final class CallWordsOutside {
    static let patience = Duration.seconds(4)
    static let betweenUpdates = Duration.seconds(2)
    public static let identifier = "call-words"

    public struct Surroundings {
        var isInFront: @MainActor () -> Bool
        var isShownElsewhere: @MainActor () -> Bool
        var words: @MainActor () -> String?
        var post: @MainActor (AlertNotificationContent) -> Void
        var withdraw: @MainActor (String) -> Void

        public init(
            isInFront: @escaping @MainActor () -> Bool,
            isShownElsewhere: @escaping @MainActor () -> Bool,
            words: @escaping @MainActor () -> String?,
            post: @escaping @MainActor (AlertNotificationContent) -> Void,
            withdraw: @escaping @MainActor (String) -> Void
        ) {
            self.isInFront = isInFront
            self.isShownElsewhere = isShownElsewhere
            self.words = words
            self.post = post
            self.withdraw = withdraw
        }
    }

    private let around: Surroundings
    private let sleep: @Sendable (Duration) async throws -> Void
    private var watching: Task<Void, Never>?
    private var shown: String?

    public init(
        _ around: Surroundings,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.around = around
        self.sleep = sleep
    }

    public func callConnected() {
        guard watching == nil else { return }
        watching = Task { [weak self, sleep] in
            var wait = Self.patience
            while (try? await sleep(wait)) != nil, !Task.isCancelled {
                guard let self else { return }
                self.look()
                wait = self.shown == nil ? Self.patience : Self.betweenUpdates
            }
        }
    }

    public func callOver() {
        watching?.cancel()
        watching = nil
        takeAway()
    }

    public func cameToFront() { takeAway() }

    private func look() {
        guard !around.isInFront(), !around.isShownElsewhere() else { return takeAway() }
        let body = around.words() ?? ""
        guard body != shown else { return }
        let notice = AlertNotificationContent(
            identifier: Self.identifier, title: tr("לחצו כאן כדי לקרוא את השיחה", "Tap here to read the call"),
            body: body, threadIdentifier: "status", isUrgent: true
        )
        around.post(shown == nil ? notice : notice.quietly())
        shown = body
    }

    private func takeAway() {
        guard shown != nil else { return }
        shown = nil
        around.withdraw(Self.identifier)
    }
}
