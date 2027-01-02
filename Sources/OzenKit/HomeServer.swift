import CoreFoundation
import Foundation

/// Captions from a computer with a graphics card on the family's own
/// network or reachable over the internet (`server/ozen_server.py`): the
/// phone streams its microphone there and gets the words back as they
/// form. The server runs the same Hebrew model as the phone, only far
/// faster, and the phone's own model takes over whenever it can't be
/// reached (see `CloudCover`).
///
/// Protocol version 1. Text frames are JSON, binary frames are audio:
/// 16 kHz mono PCM16, little-endian. The phone opens with a hello carrying
/// the pairing code; the server answers `ready` or `error`, then sends a
/// `text` frame for every pass over the line being spoken, the last one
/// marked final. A frame may also list the pass's segments with Whisper's
/// own numbers for each, so the phone can run the same checks on them
/// (`WhisperResultFilter`) as on its own model's output.
public enum HomeServer {
    public static let protocolVersion = 1
    public static let defaultPort = 8765
    /// The home computer's setup, one file to double-click, attached to
    /// every release; "latest" always serves the newest one's copy.
    public static let setupFileName = "Ozen-Home-Setup.cmd"
    public static let setupDownload = URL(string: "https://github.com/arbelonson-source/ozen/releases/latest/download/\(setupFileName)")!
    static let noAddress = "no valid server address"
    public static let waitingApproval = "waiting for home connection approval"
    static let declined = "unencrypted home connection declined"

    public static func waitingText() -> String {
        tr("ממתינים לאישור שלכם להתחבר למחשב בבית בלי הצפנה.", "Waiting for your approval to connect to the home computer without encryption.")
    }

    public static func declinedText() -> String {
        tr("החיבור לא מוצפן. אפשר לסרוק שוב את קוד ה־QR או לעדכן את אוזן במחשב.", "The connection isn’t encrypted. Scan the QR code again or update Ozen on the computer.")
    }

    static let noCode = "no pairing code"
    /// The computer's certificate is no longer the one in the QR code: only
    /// scanning the code again helps, so it is a rejection, not a lost link.
    static let pairingChanged = "certificate did not match"
    static let needsEncryption = "plain ws:// address outside the home network"
    /// The computer is on and answered, but with an error code or something
    /// the phone does not understand: a detail starting like this says so,
    /// and the rest says what came back.
    static let unsupportedLanguage = "the computer's model cannot caption this language"
    static let answeredWronglyPrefix = "the computer answered, but not as expected: "
    static let busyPrefix = answeredWronglyPrefix + "server said busy"
    /// A kind of answered-wrongly: the secure connection did not match, or something else answers on that port.
    static let secureMismatchPrefix = answeredWronglyPrefix + "secure connection: "

    /// An address typed in Settings but never saved with Return or the
    /// button, worth saving as Settings closes: going back used to drop it,
    /// and captions carried on with the address from before. Nil when
    /// there is nothing new, or when it isn't an address at all.
    public static func unsavedAddress(draft: String, saved: String) -> String? {
        let address = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard address != saved, url(from: address) != nil else { return nil }
        return address
    }

    /// What the address field shows as its row appears again (back from the
    /// setup guide, or the engine switched away and back): an address typed
    /// there stays, where it used to be replaced by the saved one and lost.
    /// A field left as `loaded` put it takes the saved address, which a
    /// pairing may have changed meanwhile.
    public static func addressField(draft: String, loaded: String, saved: String) -> String {
        draft == loaded ? saved : draft
    }

    /// A host reached without crossing the open internet: a private or
    /// tailnet address, a name with no dots, or a local or tailnet name.
    public static func isPrivate(host: String) -> Bool {
        let host = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host == "localhost" || host.hasSuffix(".local") || host.hasSuffix(".lan") || host.hasSuffix(".home.arpa") || host.hasSuffix(".ts.net") {
            return true
        }
        // The system reads a zero-padded part as octal ("010" is 8), so
        // "010.010.010.010" is not the private address it looks like.
        let octets = host.split(separator: ".", omittingEmptySubsequences: false)
            .map { $0.count > 1 && $0.hasPrefix("0") ? nil : Int($0) }
        if octets.count == 4, octets.allSatisfy({ $0 != nil && (0...255).contains($0!) }) {
            let a = octets[0]!, b = octets[1]!
            return a == 10 || a == 127 || (a == 192 && b == 168) || (a == 172 && (16...31).contains(b))
                || (a == 100 && (64...127).contains(b)) || (a == 169 && b == 254)
        }
        if host.contains(":") {
            return host == "::1" || host.hasPrefix("fe80:") || host.hasPrefix("fd") || host.hasPrefix("fc")
        }
        // One number with no dots ("3405803785", "0xcb007109") is an
        // internet address to the system, not a computer's name.
        let digits = host.hasPrefix("0x") ? host.dropFirst(2) : Substring(host)
        let hexDigits = host.hasPrefix("0x")
        if !digits.isEmpty, digits.allSatisfy({ $0.isASCII && (hexDigits ? $0.isHexDigit : $0.isNumber) }) {
            return false
        }
        return !host.contains(".")
    }

    /// An address only the home Wi‑Fi reaches: a home-network number or a
    /// .local, .lan or .home.arpa name. A tailnet address (100.64/10,
    /// .ts.net) works from anywhere, so it is not one; nor is a bare name,
    /// which a tailnet can answer too.
    public static func homeWiFiOnly(_ address: String) -> Bool {
        guard let host = parsedURL(from: address)?.host?.lowercased() else { return false }
        if host.hasSuffix(".local") || host.hasSuffix(".lan") || host.hasSuffix(".home.arpa") { return true }
        let octets = host.split(separator: ".", omittingEmptySubsequences: false)
            .map { $0.count > 1 && $0.hasPrefix("0") ? nil : Int($0) }
        guard octets.count == 4, octets.allSatisfy({ $0 != nil && (0...255).contains($0!) }) else { return false }
        let a = octets[0]!, b = octets[1]!
        return a == 10 || (a == 192 && b == 168) || (a == 172 && (16...31).contains(b)) || (a == 169 && b == 254)
    }

    /// Said to a screen reader when Save address is pressed: the button
    /// vanishes under focus, so nothing else says the address was kept.
    public static func addressSavedText(address: String) -> String {
        address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? tr("כתובת המחשב הוסרה", "Computer address removed")
            : tr("כתובת המחשב נשמרה", "Computer address saved")
    }

    /// The pin an announcement may count for the typed address: the saved pin
    /// belongs only to the saved address, and a new address clears it as it lands.
    public static func announcementPin(typed: String, saved: String, pin: String?) -> String? {
        typed.trimmingCharacters(in: .whitespacesAndNewlines) == saved ? pin : nil
    }

    /// What Save address says aloud: the saved words, then the caution Settings
    /// shows under the field for that address, as one announcement.
    public static func addressSavedAnnouncement(address: String, pin: String?) -> String {
        let saved = addressSavedText(address: address)
        let typed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if typed.isEmpty { return saved }
        if needsEncryptedAddress(address) { return saved + ". " + plainAddressRefusedText() }
        if url(from: address) == nil { return saved + ". " + tr("הכתובת לא נראית תקינה", "That address doesn’t look right") }
        if linkIsNotEncrypted(address: address, pin: pin) { return saved + ". " + linkNotEncryptedText() }
        return saved
    }

    /// What Save address says once the write is known: the failure when the
    /// phone could not keep the setting, so "saved" is never said untrue.
    public static func addressSaveOutcome(address: String, pin: String?, writeFailed: Bool) -> String {
        writeFailed ? SavingTroubleNotice.title : addressSavedAnnouncement(address: address, pin: pin)
    }

    /// The note Settings shows under the address when the home link is plain.
    public static func linkNotEncryptedText() -> String {
        tr("החיבור למחשב לא מוצפן ברשת הביתית. כדי להצפין אותו, סורקים שוב את הקוד מהמחשב.", "The link to the computer isn’t encrypted on the home Wi‑Fi. To encrypt it, scan the code from the computer again.")
    }

    /// Said to a screen reader when Save code is pressed, as the green line
    /// that appears is not announced by itself.
    public static func codeSavedText() -> String {
        tr("קוד צימוד שמור בטלפון", "Pairing code saved on the phone")
    }

    /// What a connection test says when the computer's certificate is no longer the one in the QR code.
    public static func pairingChangedText() -> String {
        tr("הצימוד עם המחשב השתנה. סרקו שוב את קוד ה־QR שלו.", "The computer’s pairing changed. Scan its QR code again.")
    }

    /// The headline the caption screen gives a home computer that turned the phone away: the same words Test connection uses.
    public static func rejectionTitle(detail: String?) -> String {
        switch detail {
        case declined: declinedText()
        case pairingChanged: pairingChangedText()
        case noCode, noAddress: tr("הכתובת או הקוד חסרים", "The address or code is missing")
        default: tr("המחשב בבית לא קיבל את קוד הצימוד", "The home computer didn’t accept the pairing code")
        }
    }

    /// What the caption screen says while the phone carries on by itself because the home computer turned it away.
    public static func rejectedCoverDetail(detail: String?) -> String {
        let pause = tr("הקישו כדי להשהות", "Tap to pause")
        switch detail {
        case pairingChanged, noCode, declined:
            return rejectionTitle(detail: detail) + " · " + pause
        default:
            return tr("המחשב בבית לא קיבל את קוד הצימוד, ממשיכים בזיהוי שבטלפון · בקשו עזרה ממי שהגדיר את הטלפון", "The home computer didn’t accept the pairing code, so the phone carries on by itself · Ask whoever set up the phone for help") + " · " + pause
        }
    }

    /// No address is saved, or the one saved is no address at all: nothing was ever asked, so the computer may well be fine.
    public static func missingAddress(_ why: EngineUnavailability?) -> Bool {
        why?.kind == .homeServerUnreachable && why?.detail == noAddress
    }

    /// What the notice and the caption screen say about a plain ws:// address the phone refuses outside the home network.
    public static func plainAddressRefusedText() -> String {
        tr("מחוץ לרשת הביתית צריך להשתמש בכתובת שמתחילה ב־wss://", "Outside the home network, use the address that starts with wss://")
    }

    /// The computer answered, but with an error code or a reply the phone does not understand: it is on and awake, so checking that it is on would send her the wrong way. A retry may still work once the computer's Ozen is restarted, so it is retried like a computer that did not answer.
    public static func answeredWrongly(_ why: EngineUnavailability?) -> Bool {
        why?.kind == .homeServerUnreachable && why?.detail.hasPrefix(answeredWronglyPrefix) == true
    }

    /// Every session on the computer is taken (it keeps sixteen open): the computer is on and fine, and a try a little later gets a place, so it is retried on the usual schedule like any answer the phone did not expect.
    public static func busy(_ why: EngineUnavailability?) -> Bool {
        why?.kind == .homeServerUnreachable && why?.detail.hasPrefix(busyPrefix) == true
    }

    public static func busyText() -> String {
        tr("המחשב בבית עסוק עם טלפונים אחרים. אוזן תנסה שוב בעוד רגע.", "The home computer is busy with other phones. Ozen tries again in a moment.")
    }

    /// The computer's model cannot caption the chosen language: restarting it or scanning its code again changes nothing, and a retry asks the same question, so only another language, another engine or a new model on the computer helps.
    public static func languageNotCovered(_ why: EngineUnavailability?) -> Bool {
        why?.kind == .homeServerUnreachable && why?.detail == unsupportedLanguage
    }

    /// The caption screen's headline for it.
    public static func languageNotCoveredTitle(language: UILanguage) -> String {
        tr("המחשב בבית לא יכול לתמלל בשפה %1", "The home computer can’t caption %1", args: ["\(language.spokenName)"])
    }

    /// What the stopped-captions notice says, which does not know the language.
    public static func languageNotCoveredNoticeText() -> String {
        tr("המחשב בבית לא יכול לתמלל את השפה הזאת.", "The home computer can’t caption this language.") + " " + tr("פתחו את אוזן כדי להמשיך.", "Open Ozen to continue.")
    }

    /// What the caption screen says while the phone carries on by itself because the computer cannot caption the language; nil for any other cause.
    public static func languageCoverDetail(detail: String?, language: UILanguage) -> String? {
        guard detail == unsupportedLanguage else { return nil }
        return tr("המחשב בבית לא יכול לתמלל בשפה %1, ממשיכים בזיהוי שבטלפון", "The home computer can’t caption %1, so the phone carries on by itself", args: ["\(language.spokenName)"])
            + " · " + tr("הקישו כדי להשהות", "Tap to pause")
    }

    /// What the caption screen, the cover line and the notice say about a computer that answered wrongly.
    public static func answeredWronglyText(detail: String? = nil) -> String {
        if detail?.hasPrefix(secureMismatchPrefix) == true { return secureMismatchText() }
        if detail?.hasPrefix(busyPrefix) == true { return busyText() }
        return tr("המחשב ענה, אבל לא כפי שאוזן ציפתה. הפעילו מחדש את אוזן במחשב, או סרקו שוב את קוד ה־QR שלו.", "The computer answered, but not as Ozen expected. Restart Ozen on the computer, or scan its QR code again.")
    }

    /// What a connection error means for the home computer: a failed secure handshake, a certificate the system does not trust, a reply that is not a WebSocket answer, or an HTTP refusal of the upgrade all mean something answered on that port, so the computer is on. Anything else (no route, refused, timed out, name not found) stays "unreachable".
    static func connectionFailure(_ error: any Error, prefix: String = "") -> EngineUnavailability {
        if let question = error as? HomeQuestion {
            return question == .waiting ? .homeServerUnreachable(waitingApproval) : .homeServerRejected(declined)
        }
        if error is SocketRefused { return .homeServerUnreachable("\(secureMismatchPrefix)\(error)") }
        if let code = (error as? URLError)?.code, !droppedMidway(error) {
            switch code {
            case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid,
                 .serverCertificateHasUnknownRoot, .clientCertificateRejected, .clientCertificateRequired, .cannotParseResponse, .badServerResponse:
                return .homeServerUnreachable("\(secureMismatchPrefix)\(error)")
            default: break
            }
        }
        return .homeServerUnreachable("\(prefix)\(error)")
    }

    /// A connection that was reset, broken or closed while the secure handshake ran (Wi-Fi drop, computer asleep) is not evidence of a mismatch; the underlying POSIX or TLS-closed code tells them apart, whether it is a child error or the stream error keys (domain 1 POSIX, 3 SSL) that URLSession puts on the error itself or on a CFNetwork error under it.
    private static func droppedMidway(_ error: any Error) -> Bool {
        let posix: Set<Int> = [Int(ECONNRESET), Int(EPIPE), Int(ECONNABORTED), Int(ENOTCONN)]
        let closed: Set<Int> = [-9805, -9806, -9816]
        var current: NSError? = error as NSError
        while let ns = current {
            if ns.domain == NSPOSIXErrorDomain, posix.contains(ns.code) { return true }
            if ns.domain == NSOSStatusErrorDomain, closed.contains(ns.code) { return true }
            let streamDomain = (ns.userInfo["_kCFStreamErrorDomainKey"] as? NSNumber)?.intValue
            if let streamCode = (ns.userInfo["_kCFStreamErrorCodeKey"] as? NSNumber)?.intValue {
                if streamDomain == 1, posix.contains(streamCode) { return true }
                if streamDomain == 3, closed.contains(streamCode) { return true }
            }
            current = ns.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }

    /// The computer answered, but the secure connection did not match or something else answers on its port: it is on, so checking the power would send her the wrong way.
    public static func secureMismatchText() -> String {
        tr("המחשב ענה, אבל החיבור המאובטח לא תאם, או שמשהו אחר עונה בפורט הזה. בדקו את מספר הפורט בהגדרות המחשב בבית, או סרקו שוב את קוד ה־QR שלו.", "The computer answered, but the secure connection didn’t match, or something else is answering on that port. Check the port number in the home computer settings, or scan its QR code again.")
    }

    /// What the caption screen says while the phone carries on by itself because the address never allowed asking the computer, or the computer answered wrongly; nil for a computer that simply did not answer.
    public static func addressCoverDetail(detail: String?) -> String? {
        let pause = tr("הקישו כדי להשהות", "Tap to pause")
        switch detail {
        case waitingApproval: return waitingText() + " · " + pause
        case noAddress: return rejectionTitle(detail: noAddress) + " · " + pause
        case needsEncryption: return plainAddressRefusedText() + " · " + pause
        case let detail? where detail.hasPrefix(answeredWronglyPrefix): return answeredWronglyText(detail: detail) + " · " + pause
        default: return nil
        }
    }

    /// What a connection test that got no answer says. Paired at home, the
    /// saved address is often one only the home Wi‑Fi reaches; tested away
    /// from home it never answers, and "check that the computer is on" sent
    /// her to a computer that was fine.
    public static func unreachableText(address: String, localNetworkHint: Bool = false) -> String {
        let base = homeWiFiOnly(address)
            ? tr("אין תשובה מהמחשב. הכתובת הזאת עובדת רק ב־Wi‑Fi של הבית. בבית, בדקו שהמחשב דלוק ולא במצב שינה. מחוץ לבית, השתמשו בכתובת שמתחילה ב־wss://", "No answer from the computer. This address works only on the home Wi‑Fi. At home, check that the computer is on and awake. Away from home, use the address that starts with wss://")
            : tr("אין תשובה מהמחשב. בדקו שהוא דלוק, לא במצב שינה ומחובר לאינטרנט.", "No answer from the computer. Check that it’s on, awake (not asleep) and connected to the internet.")
        let moved = tr("אם עבר לרשת חדשה, סרקו שוב את קוד ה־QR שלו.", "If it moved to a new network, scan its QR code again.")
        guard localNetworkHint else { return base + " " + moved }
        return base + " " + moved + " " + tr("בדקו גם שאוזן מורשית בהגדרות › פרטיות ואבטחה › רשת מקומית.", "Also check that Ozen is allowed under Settings › Privacy & Security › Local Network.")
    }

    /// The same, when no backup is on the phone and the tap opens the
    /// backup settings instead of retrying.
    public static func unreachableBackupDetail(localNetworkHint: Bool = false) -> String {
        localNetworkHint
            ? tr("בדקו שהמחשב דלוק ומחובר, ושאוזן מורשית בהגדרות › פרטיות ואבטחה › רשת מקומית. אם עבר לרשת חדשה, סרקו שוב את קוד ה־QR שלו · הקישו כדי להוסיף גיבוי בטלפון", "Check that the computer is on and connected, and that Ozen is allowed under Settings › Privacy & Security › Local Network. If it moved to a new network, scan its QR code again · Tap to add a backup on the phone")
            : tr("בדקו שהמחשב דלוק ומחובר. אם עבר לרשת חדשה, סרקו שוב את קוד ה־QR שלו · הקישו כדי להוסיף גיבוי בטלפון", "Check that the computer is on and connected. If it moved to a new network, scan its QR code again · Tap to add a backup on the phone")
    }

    /// What the banner says when the phone could not reach the computer
    /// and a retry is on offer. Two causes it can't tell from a computer
    /// that is off: the computer got a new address (only scanning its QR
    /// code again fixes that) and, on the iPhone, a refused Local Network
    /// permission (iOS reports it like any other failed connection, so
    /// the iPhone always names it).
    public static func unreachableDetail(localNetworkHint: Bool = false) -> String {
        localNetworkHint
            ? tr("בדקו שהמחשב דלוק ומחובר, ושאוזן מורשית בהגדרות › פרטיות ואבטחה › רשת מקומית. אם עבר לרשת חדשה, סרקו שוב את קוד ה־QR שלו · הקישו כדי לנסות שוב", "Check that the computer is on and connected, and that Ozen is allowed under Settings › Privacy & Security › Local Network. If it moved to a new network, scan its QR code again · Tap to try again")
            : tr("בדקו שהמחשב דלוק ומחובר. אם עבר לרשת חדשה, סרקו שוב את קוד ה־QR שלו · הקישו כדי לנסות שוב", "Check that the computer is on and connected. If it moved to a new network, scan its QR code again · Tap to try again")
    }

    /// "192.168.1.20", "grandma-pc:8765", "ws://…" or "wss://…" all work;
    /// a bare host gets the default port and plain `ws`. Unencrypted audio
    /// may only go to a computer on the home network or the family's
    /// tailnet: plain `ws` to one out on the internet (a typo such as
    /// 192.186… for 192.168…) would carry the pairing code, the names list
    /// and the sound in the clear, so it is no address at all.
    public static func url(from address: String) -> URL? {
        guard let url = parsedURL(from: address) else { return nil }
        return url.scheme?.lowercased() == "wss" || isPrivate(host: url.host ?? "") ? url : nil
    }

    /// Refused by `url(from:)` only for being plain `ws` out on the
    /// internet, so Settings can say to use the wss:// address instead of
    /// that it doesn't look like an address.
    public static func needsEncryptedAddress(_ address: String) -> Bool {
        parsedURL(from: address) != nil && url(from: address) == nil
    }

    /// Captions stopped by such an address: a retry asks with the same one,
    /// so only a new address in Settings helps, and the computer itself may
    /// well be on.
    public static func refusedPlainAddress(_ why: EngineUnavailability?) -> Bool {
        why?.kind == .homeServerUnreachable && why?.detail == needsEncryption
    }

    /// A plain ws:// link on the home network with no pin saved: a pairing
    /// from before the link could be encrypted there.
    public static func linkIsNotEncrypted(address: String, pin: String?) -> Bool {
        pin == nil && url(from: address)?.scheme?.lowercased() == "ws"
    }

    private static func parsedURL(from address: String) -> URL? {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(" ") else { return nil }
        // "wss://wss://…", an address pasted into one already there, would
        // otherwise pass with the host "wss" and only ever fail to connect.
        guard trimmed.components(separatedBy: "://").count <= 2 else { return nil }
        var withScheme = trimmed.contains("://") ? trimmed : "ws://" + trimmed
        // Tailscale and browsers show the home computer as https://; the
        // same server answers there as wss://.
        if withScheme.lowercased().hasPrefix("https://") { withScheme = "wss://" + withScheme.dropFirst(8) }
        guard var parts = URLComponents(string: withScheme),
              let scheme = parts.scheme?.lowercased(), scheme == "ws" || scheme == "wss",
              let host = parts.host, !host.isEmpty
        else { return nil }
        if parts.port == nil, !trimmed.contains("://") { parts.port = defaultPort }
        return parts.url
    }

    /// `purpose` is "check" for a connection test that closes straight
    /// after `ready`, "captions" for a stream; `client` names the app build
    /// and system, so the server's log shows which phone came by and why.
    public static func hello(
        token: String,
        languageCode: String,
        vocabulary: [String],
        purpose: String = "captions",
        client: String = "",
        beam: Int? = nil
    ) -> String {
        var fields: [String: Any] = [
            "type": "hello",
            "version": protocolVersion,
            "token": token,
            "language": languageCode,
            "vocabulary": vocabulary,
            "purpose": purpose,
            "client": client,
        ]
        if let beam { fields["beam"] = beam }
        return encode(fields)
    }

    public static func vocabularyUpdate(_ terms: [String]) -> String {
        encode(["type": "vocabulary", "terms": terms])
    }

    public static let end = #"{"type":"end"}"#

    /// A diagnostics report for the server to keep, so whoever looks after
    /// the phone can read it on the computer without her sharing anything.
    public static func report(_ text: String) -> String {
        encode(["type": "report", "text": text])
    }

    /// Clipped to the 16-bit range; the server wants the raw level, since
    /// its speech detector is tuned on the same quiet measurement-mode
    /// audio the phone's is.
    public static func pcm16(_ samples: [Float]) -> Data {
        var data = Data(capacity: samples.count * 2)
        for sample in samples {
            let value = Int16(max(-1, min(1, sample.isFinite ? sample : 0)) * 32767)
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        return data
    }

    private static func encode(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}

/// The link a home server's pairing page shows as a QR code:
/// `ozen://pair?address=wss://…&code=…`. The phone's camera opens it in
/// the app, which asks before using it: a link like this points the
/// microphone at whatever computer it names.
public struct HomeServerPairing: Sendable, Equatable {
    public static let scheme = "ozen"
    public let address: String
    public let code: String
    /// The fingerprint of a home computer's own certificate (see
    /// `CertificatePin`); nil for an address with a real certificate.
    public let pin: String?

    public init?(address: String, code: String, pin: String? = nil) {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let code = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = HomeServer.url(from: address),
              !code.isEmpty, code.count <= 200, !code.contains(where: \.isWhitespace)
        else { return nil }
        if let pin, !CertificatePin.isWellFormed(pin) { return nil }
        // A pin is for an encrypted link: with a plain ws:// address it would
        // protect nothing and only hide the note that the link isn't encrypted.
        if pin != nil, url.scheme?.lowercased() != "wss" { return nil }
        self.address = address
        self.code = code
        self.pin = pin
    }

    /// Meant as a pairing link, whether or not it survived the trip: a
    /// damaged one has to be reported, not silently ignored.
    public static func isPairingLink(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == scheme else { return false }
        // "ozen:pair?…": the "//" lost on the way leaves no host at all.
        return url.host?.lowercased() == "pair" || (url.host == nil && url.absoluteString.lowercased().hasPrefix("\(scheme):pair"))
    }

    /// A link that lost its "//" on the way ("ozen:pair?address=…") still
    /// pairs: everything it needs is there, and the computer still checks
    /// the code.
    public init?(url: URL) {
        guard let pairing = Self.fields(of: url), pairing.linkMayPair else { return nil }
        self = pairing
    }

    /// A whole pairing link turned down for where it points, which the
    /// phone has to say instead of calling it garbled.
    public static func isRefusedLink(_ url: URL) -> Bool {
        fields(of: url)?.linkMayPair == false
    }

    /// Anyone can make a link, so one pairs only over encryption, and with
    /// the computer's own certificate checked when it is on the home
    /// network. A .ts.net or internet name has a real certificate instead,
    /// and a pin on an internet name is refused. "@" and "%" could make the address look
    /// like a different computer than the one the phone connects to.
    public var linkMayPair: Bool {
        guard !address.contains("@"), !address.contains("%"),
              let url = HomeServer.url(from: address), url.scheme?.lowercased() == "wss",
              let host = url.host?.lowercased(), !host.isEmpty
        else { return false }
        if pin != nil { return HomeServer.isPrivate(host: host) }
        return host.hasSuffix(".ts.net") || !HomeServer.isPrivate(host: host)
    }

    private static func fields(of url: URL) -> HomeServerPairing? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == Self.scheme,
              parts.host?.lowercased() == "pair" || (parts.host == nil && ["pair", "pair/"].contains(parts.path.lowercased())),
              let address = parts.queryItems?.first(where: { $0.name == "address" })?.value,
              let code = parts.queryItems?.first(where: { $0.name == "code" })?.value
        else { return nil }
        // A "pin" with nothing after it was cut short: pairing without it
        // would drop the check the link asked for. As on Android.
        let pin = parts.queryItems?.first(where: { $0.name == "pin" })
        if let pin, pin.value == nil { return nil }
        return HomeServerPairing(address: address, code: code, pin: pin?.value)
    }

    public static func refusedLinkTitle(in language: UILanguage = Localization.language) -> String {
        tr("אוזן לא השתמשה בקישור הזה", "Ozen didn’t use this link", in: language)
    }

    public static func refusedLinkText(in language: UILanguage = Localization.language) -> String {
        tr(
            "הקישור הזה לא מוביל לחיבור מוצפן ובטוח, ולכן אוזן לא השתמשה בו. אם המחשב הוא שלכם, עדכנו בו את אוזן וסרקו שוב את הקוד שלו.",
            "This link doesn’t lead to a safely encrypted connection, so Ozen didn’t use it. If the computer is yours, update Ozen on it and scan its code again.",
            in: language
        ) + "\n\n" + tr(
            "אפשר גם להקליד את הכתובת ואת הקוד שמופיעים מתחת לריבוע: בהגדרות, בוחרים ״המחשב בבית״ תחת ״מנוע תמלול״ וממלאים את שתי התיבות.",
            "You can also type in the address and code shown under the square: in Settings, choose “Home computer” under “Transcription engine” and fill in both boxes.",
            in: language
        )
    }

    /// The computer's name as a person would recognise it: its host.
    public var computerName: String {
        HomeServer.url(from: address)?.host ?? address
    }

    public var isOutsideHome: Bool {
        let host = HomeServer.url(from: address)?.host ?? ""
        return host.isEmpty || host.contains("%") || !HomeServer.isPrivate(host: host)
    }

    /// Without a pin nothing ties the name to a computer at home (anyone
    /// can name a .ts.net computer), so the warning is the internet one.
    public func confirmationText(in language: UILanguage = Localization.language) -> String {
        if isOutsideHome || pin == nil || computerName.lowercased().hasSuffix(".ts.net") {
            let shown = language.isRightToLeft ? "\u{2066}\(address)\u{2069}" : address
            return tr(
                "המחשב הזה לא ברשת הביתית שלכם: קול השיחות שלכם יישלח דרך האינטרנט אל %1. התחברו רק אם הגדרתם את המחשב הזה בעצמכם.",
                "This computer is not on your home network: the sound of your conversations would go over the internet to %1. Only connect if you set this computer up yourself.",
                args: ["\(shown)"],
                in: language
            )
        }
        return tr(
            "הקישור הזה שולח את הקול למחשב %1, שיוצר ממנו את הכתוביות. התחברו רק אם סרקתם אותו עכשיו בדף הצימוד של מחשב שלכם או של המשפחה, והדף מציג את אותו השם.",
            "This link sends the sound for captions to the computer %1. Only connect if you just scanned it on the pairing page of your own or your family’s computer, and that page shows the same name.",
            args: ["\(computerName)"],
            in: language
        )
    }

    public var url: URL {
        var parts = URLComponents()
        parts.scheme = Self.scheme
        parts.host = "pair"
        parts.queryItems = [URLQueryItem(name: "address", value: address), URLQueryItem(name: "code", value: code)]
        if let pin { parts.queryItems?.append(URLQueryItem(name: "pin", value: pin)) }
        return parts.url!
    }
}

/// The answer to "Test connection" in the home computer's settings.
public enum HomeServerCheck: Sendable, Equatable {
    case connected(milliseconds: Int)
    case codeRefused
    case pairingChanged
    case declined
    case unreachable
    case notSetUp
    case needsEncryptedAddress
    case answeredWrongly
    case busy
    case secureMismatch
    case languageNotCovered

    public init(availability: EngineAvailability, seconds: Double) {
        switch availability {
        case .available:
            self = .connected(milliseconds: max(0, Int((seconds * 1000).rounded())))
        case .unavailable(let why):
            switch why.kind {
            case .homeServerRejected:
                switch why.detail {
                case HomeServer.declined: self = .declined
                case HomeServer.noCode: self = .notSetUp
                case HomeServer.pairingChanged: self = .pairingChanged
                default: self = .codeRefused
                }
            case .homeServerUnreachable:
                switch why.detail {
                case HomeServer.noAddress: self = .notSetUp
                case HomeServer.needsEncryption: self = .needsEncryptedAddress
                case HomeServer.unsupportedLanguage: self = .languageNotCovered
                case let detail where detail.hasPrefix(HomeServer.secureMismatchPrefix): self = .secureMismatch
                case let detail where detail.hasPrefix(HomeServer.busyPrefix): self = .busy
                case let detail where detail.hasPrefix(HomeServer.answeredWronglyPrefix): self = .answeredWrongly
                default: self = .unreachable
                }
            default: self = .unreachable
            }
        }
    }
}

public enum HomeServerMessage: Sendable, Equatable {
    case ready(model: String, release: String? = nil)
    case refused(code: String, detail: String)
    case reportSaved(name: String)
    case skipped
    case text(utterance: Int, text: String, isFinal: Bool, confidence: Float?, segments: [WhisperSegmentSummary]?, endSample: Int? = nil, startSample: Int? = nil, cutOff: Bool = false, forcedCut: Bool = false)

    public init?(json: String) {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = object["type"] as? String
        else { return nil }
        switch type {
        case "ready":
            self = .ready(model: object["model"] as? String ?? "", release: object["server"] as? String)
        case "error":
            self = .refused(code: object["code"] as? String ?? "", detail: object["detail"] as? String ?? "")
        case "skipped":
            self = .skipped
        case "report_saved":
            self = .reportSaved(name: object["name"] as? String ?? "")
        case "text":
            guard let utterance = object["utterance"] as? Int,
                  let text = object["text"] as? String,
                  let isFinal = object["final"] as? Bool
            else { return nil }
            let confidence = (object["confidence"] as? NSNumber).map { Float(truncating: $0) }
            let segments = (object["segments"] as? [[String: Any]]).map { list in
                list.compactMap { segment -> WhisperSegmentSummary? in
                    guard let text = segment["text"] as? String else { return nil }
                    func number(_ key: String, _ fallback: Float) -> Float {
                        (segment[key] as? NSNumber).map { Float(truncating: $0) } ?? fallback
                    }
                    return WhisperSegmentSummary(
                        text: text,
                        noSpeechProb: number("no_speech", 0),
                        avgLogprob: number("logprob", 0),
                        compressionRatio: number("compression", 1)
                    )
                }
            }
            func sample(_ key: String) -> Int? {
                guard let seconds = object[key] as? NSNumber, CFGetTypeID(seconds) != CFBooleanGetTypeID(),
                      seconds.doubleValue >= 0 else { return nil }
                return Int(exactly: (seconds.doubleValue * 16_000).rounded())
            }
            let start = sample("start_s")
            let end = sample("end_s").flatMap { end in
                end > 0 && (object["start_s"] == nil || (start ?? end) < end) ? end : nil
            }
            self = .text(utterance: utterance, text: text, isFinal: isFinal, confidence: confidence,
                         segments: segments, endSample: end, startSample: start, cutOff: isFinal && object["cut_off"] as? Bool == true, forcedCut: object["forced_cut"] as? Bool == true)
        default:
            return nil
        }
    }
}

/// What a socket's receive throws when the other side closed the
/// connection with a code, so a cloud service's reason can be read.
public struct SocketClosed: Error, Equatable, Sendable {
    public var code: Int
    public var reason: String

    public init(code: Int, reason: String) {
        self.code = code
        self.reason = reason
    }
}

/// What a socket throws when the server answered the request to open it
/// with an HTTP status instead of opening the connection.
public struct SocketRefused: Error, Equatable, Sendable {
    public var status: Int

    public init(status: Int) {
        self.status = status
    }
}

/// One open connection to the server. The real one wraps
/// `URLSessionWebSocketTask` (OzenPlatform); tests script a fake.
public protocol HomeServerSocket: Sendable {
    func send(text: String) async throws
    func send(data: Data) async throws
    /// The next text frame; throws once the connection is closed, as
    /// `SocketClosed` when the other side gave a code.
    func receive() async throws -> String
    /// Returns when the server answers a ping; throws if the connection
    /// closes first.
    func ping() async throws
    func close() async
}

public protocol HomeServerConnecting: Sendable {
    func open(_ url: URL) async throws -> any HomeServerSocket
    /// With a pin, the server's certificate is accepted if and only if it
    /// has that fingerprint (see `CertificatePin`); without one, as `open(_:)`.
    func open(_ url: URL, pinnedTo pin: String?) async throws -> any HomeServerSocket
}

extension HomeServerConnecting {
    public func open(_ url: URL, pinnedTo pin: String?) async throws -> any HomeServerSocket {
        try await open(url)
    }
}

/// Opens a connection that has to carry headers when it opens, such as a
/// cloud service's key (see `CloudStreamEngine`).
public protocol CloudSocketConnecting: Sendable {
    func open(_ url: URL, headers: [String: String]) async throws -> any HomeServerSocket
}

extension EngineUnavailability {
    static func homeServerUnreachable(_ detail: String) -> EngineUnavailability {
        EngineUnavailability(kind: .homeServerUnreachable, detail: detail)
    }

    static func homeServerRejected(_ detail: String) -> EngineUnavailability {
        EngineUnavailability(kind: .homeServerRejected, detail: detail)
    }
}
