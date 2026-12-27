import Foundation

/// The phone number of whoever set up this phone. Several problems tell the
/// reader to ask them for help; with a number saved, that is one button
/// that writes the message.
///
/// A message and not a call: she can't hear the call.
public enum HelperContact {
    /// What was typed, as a messages app takes it, or nil when it is no
    /// phone number.
    public static func dialable(_ typed: String) -> String? {
        var number = ""
        for scalar in typed.unicodeScalars {
            if let digit = scalar.properties.numericValue, scalar.properties.numericType == .decimal {
                number += String(Int(digit))
            } else if scalar == "+", number.isEmpty {
                number = "+"
            } else if CharacterSet.letters.contains(scalar) {
                return nil
            }
        }
        return (7...15).contains(number.filter(\.isNumber).count) ? number : nil
    }

    /// What to write to them, or nil for a problem she can fix herself or
    /// that passes. `why` is what stopped the captions, or what has the
    /// phone covering for another engine.
    public static func problem(_ why: EngineUnavailability?) -> String? {
        guard let why else { return nil }
        switch why.kind {
        case .cloudKeyNeeded:
            return why.cloudKeyWasRejected ? CloudKeyCheck.rejected.message : tr("התמלול בענן לא מוגדר", "Cloud transcription isn’t set up")
        case .cloudOutOfCredit:
            return tr("נגמר הקרדיט לתמלול בענן", "Cloud transcription’s budget ran out")
        case .homeServerRejected:
            return HomeServer.rejectionTitle(detail: why.detail)
        case .homeServerUnreachable where HomeServer.missingAddress(why):
            return HomeServer.rejectionTitle(detail: why.detail)
        default:
            return nil
        }
    }

    public static func message(problem: String) -> String {
        tr("אפשר לעזור לי עם אוזן בטלפון שלי? כתוב שם: %1", "Can you help me with Ozen on my phone? It says: %1", args: ["\(problem)"])
    }

    public static func buttonTitle() -> String {
        tr("לכתוב למי שהגדיר את הטלפון", "Text whoever set up the phone")
    }

    /// Opens the messages app with the message written and not yet sent.
    public static func messageURL(to typed: String, problem: String) -> URL? {
        guard let number = dialable(typed) else { return nil }
        var unreserved = CharacterSet.alphanumerics
        unreserved.insert(charactersIn: "-._~")
        guard let body = message(problem: problem).addingPercentEncoding(withAllowedCharacters: unreserved) else { return nil }
        // iOS wants "&" here, where Android and the standard have "?".
        return URL(string: "sms:\(number)&body=\(body)")
    }
}
