import Foundation

public enum CloudKeyCheck: Sendable, Equatable {
    case accepted
    case rejected
    case noCredit
    case unreachable

    public static func cleanedKey(_ text: String) -> String? {
        let visible = text.unicodeScalars.filter {
            !$0.properties.isWhitespace && $0.properties.generalCategory != .control && $0.properties.generalCategory != .format
        }
        let key = String(visible)
        return key.isEmpty ? nil : key
    }

    public static func result(for provider: CloudProvider, key: String, http: any CloudHTTP) async -> CloudKeyCheck {
        guard let key = cleanedKey(key) else { return .rejected }
        let response: CloudHTTPResponse
        do {
            response = try await http.send(provider.keyCheckRequest(apiKey: key))
        } catch {
            return .unreachable
        }
        if provider.modelListingDenied(response) { return .unreachable }
        if provider.acceptsKeyCheck(response) {
            return provider.hasCreditLeft(keyCheck: response) ? .accepted : .noCredit
        }
        switch provider.failure(from: response) {
        case .keyRejected, .keyMissing: return .rejected
        case .outOfCredit: return .noCredit
        case .rateLimited, .offline, .timedOut, .secureLinkFailed, .serverTrouble, .badReply: return .unreachable
        }
    }
}

extension CloudKeyCheck {
    public var refusesKey: Bool {
        self == .rejected || self == .noCredit
    }

    public var message: String {
        switch self {
        case .accepted:
            tr("המפתח נבדק והשירות קיבל אותו", "The key was checked and the service accepted it")
        case .rejected:
            tr("השירות לא קיבל את המפתח. בדקו שהעתקתם אותו במלואו.", "The service didn’t accept this key. Check that you copied all of it.")
        case .noCredit:
            tr("המפתח תקין, אבל נגמר הקרדיט. הוסיפו קרדיט באתר של השירות.", "The key is valid, but it has no credit left. Add credit at the service.")
        case .unreachable:
            tr("לא הצלחנו לבדוק את המפתח עכשיו. הוא נשמר, ונבדוק שוב כשהכתוביות יתחילו.", "Couldn’t check the key right now. It’s saved, and it’s checked again when captions start.")
        }
    }
}
