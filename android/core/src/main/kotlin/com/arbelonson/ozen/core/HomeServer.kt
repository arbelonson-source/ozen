package com.arbelonson.ozen.core

import java.net.IDN
import java.net.URI
import java.net.URISyntaxException
import java.net.URLDecoder
import java.text.BreakIterator
import java.util.Locale
import java.util.TreeMap
import kotlin.math.roundToInt
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/**
 * Captions from a computer with a graphics card on the family's own
 * network or reachable over the internet (`server/ozen_server.py`): the
 * phone streams its microphone there and gets the words back as they
 * form. The server runs the same Hebrew model as the phone, only far
 * faster, and the phone's own model takes over whenever it can't be
 * reached (see `CloudCover`).
 *
 * Protocol version 1. Text frames are JSON, binary frames are audio:
 * 16 kHz mono PCM16, little-endian. The phone opens with a hello carrying
 * the pairing code; the server answers `ready` or `error`, then sends a
 * `text` frame for every pass over the line being spoken, the last one
 * marked final. A frame may also list the pass's segments with Whisper's
 * own numbers for each, so the phone can run the same checks on them
 * (`WhisperResultFilter`) as on its own model's output.
 */
object HomeServer {
    const val PROTOCOL_VERSION = 1
    const val DEFAULT_PORT = 8765

    /**
     * The home computer's setup, one file to double-click, attached to
     * every release; "latest" always serves the newest one's copy.
     */
    const val SETUP_FILE_NAME = "Ozen-Home-Setup.cmd"
    val setupDownload: URI = URI("https://github.com/arbelonson-source/ozen/releases/latest/download/$SETUP_FILE_NAME")
    internal const val NO_ADDRESS = "no valid server address"
    internal const val NO_CODE = "no pairing code"

    /**
     * A pairing code is saved, but the phone could not open it just now (its
     * key store did not answer). The pairing is fine and the code is there
     * the next time, so this is a lost link that is tried again, not a rejection.
     */
    const val CODE_NOT_OPENED = "the saved pairing code could not be opened just now"

    const val WAITING_APPROVAL = "waiting for home connection approval"
    internal const val DECLINED = "unencrypted home connection declined"

    fun waitingText(): String = tr("ממתינים לאישור שלכם להתחבר למחשב בבית בלי הצפנה.", "Waiting for your approval to connect to the home computer without encryption.")
    fun declinedText(): String = tr("החיבור לא מוצפן. אפשר לסרוק שוב את קוד ה־QR או לעדכן את אוזן במחשב.", "The connection isn’t encrypted. Scan the QR code again or update Ozen on the computer.")

    /**
     * The computer's certificate is no longer the one in the QR code: only
     * scanning the code again helps, so it is a rejection, not a lost link.
     */
    internal const val PAIRING_CHANGED = "certificate did not match"
    const val NEEDS_ENCRYPTION = "plain ws:// address outside the home network"

    /**
     * The computer is on and answered, but with an error code or something
     * the phone does not understand: a detail starting like this says so,
     * and the rest says what came back.
     */
    const val UNSUPPORTED_LANGUAGE = "the computer's model cannot caption this language"
    const val ANSWERED_WRONGLY_PREFIX = "the computer answered, but not as expected: "
    const val BUSY_PREFIX = ANSWERED_WRONGLY_PREFIX + "server said busy"
    const val SECURE_MISMATCH_PREFIX = ANSWERED_WRONGLY_PREFIX + "secure connection: "
    const val END = """{"type":"end"}"""

    /**
     * An address typed in Settings but never saved with Return or the
     * button, worth saving as Settings closes: going back used to drop it,
     * and captions carried on with the address from before. Null when
     * there is nothing new, or when it isn't an address at all.
     */
    fun unsavedAddress(draft: String, saved: String): String? {
        val address = homeServerTrimmed(draft)
        if (address == saved || url(address) == null) return null
        return address
    }

    /**
     * What the address field shows as its row appears again (back from the
     * setup guide, or the engine switched away and back): an address typed
     * there stays, where it used to be replaced by the saved one and lost.
     * A field left as [loaded] put it takes the saved address, which a
     * pairing may have changed meanwhile.
     */
    fun addressField(draft: String, loaded: String, saved: String): String =
        if (draft == loaded) saved else draft

    /**
     * A host reached without crossing the open internet: a private or
     * tailnet address, a name with no dots, or a local or tailnet name.
     */
    fun isPrivate(host: String): Boolean {
        val name = host.lowercase(Locale.ROOT).trim { it == '[' || it == ']' }
        if (name == "localhost" || name.endsWith(".local") || name.endsWith(".lan") || name.endsWith(".home.arpa") || name.endsWith(".ts.net")) {
            return true
        }
        // The system reads a zero-padded part as octal ("010" is 8), so
        // "010.010.010.010" is not the private address it looks like.
        val octets = name.split(".").map { if (it.length > 1 && it.startsWith("0")) null else asciiInteger(it) }
        if (octets.size == 4 && octets.all { it != null && it in 0..255 }) {
            val a = octets[0]!!
            val b = octets[1]!!
            return a == 10 || a == 127 || (a == 192 && b == 168) || (a == 172 && b in 16..31) ||
                (a == 100 && b in 64..127) || (a == 169 && b == 254)
        }
        if (name.contains(":")) {
            return name == "::1" || name.startsWith("fe80:") || name.startsWith("fd") || name.startsWith("fc")
        }
        // One number with no dots ("3405803785", "0xcb007109") is an
        // internet address to the system, not a computer's name.
        val hexDigits = name.startsWith("0x")
        val digits = if (hexDigits) name.substring(2) else name
        if (digits.isNotEmpty() && digits.all { it.code < 128 && (if (hexDigits) it in '0'..'9' || it in 'a'..'f' else it in '0'..'9') }) {
            return false
        }
        return !name.contains(".")
    }

    /**
     * An address only the home Wi‑Fi reaches: a home-network number or a
     * .local, .lan or .home.arpa name. A tailnet address (100.64/10, .ts.net)
     * works from anywhere, so it is not one; nor is a bare name, which a
     * tailnet can answer too.
     */
    fun homeWiFiOnly(address: String): Boolean {
        val host = parsedURL(address)?.let { hostOf(it) }?.lowercase(Locale.ROOT) ?: return false
        if (host.endsWith(".local") || host.endsWith(".lan") || host.endsWith(".home.arpa")) return true
        val octets = host.split(".").map { if (it.length > 1 && it.startsWith("0")) null else asciiInteger(it) }
        if (octets.size != 4 || octets.any { it == null || it !in 0..255 }) return false
        val a = octets[0]!!
        val b = octets[1]!!
        return a == 10 || (a == 192 && b == 168) || (a == 172 && b in 16..31) || (a == 169 && b == 254)
    }

    /** Said to a screen reader when Save address is pressed: the button vanishes under focus, so nothing else says the address was kept. */
    fun addressSavedText(address: String): String =
        if (address.isBlank()) tr("כתובת המחשב הוסרה", "Computer address removed") else tr("כתובת המחשב נשמרה", "Computer address saved")

    /** The pin an announcement may count for the typed address: the saved pin belongs only to the saved address. */
    fun announcementPin(typed: String, saved: String, pin: String?): String? =
        if (typed.trim() == saved) pin else null

    /** What Save address says aloud: the saved words, then the caution Settings shows under the field for that address, as one announcement. */
    fun addressSavedAnnouncement(address: String, pin: String?): String {
        val saved = addressSavedText(address)
        return when {
            address.isBlank() -> saved
            needsEncryptedAddress(address) -> saved + ". " + plainAddressRefusedText()
            url(address) == null -> saved + ". " + tr("הכתובת לא נראית תקינה", "That address doesn’t look right")
            homeLinkIsPlain(address, pin) -> saved + ". " + linkNotEncryptedText()
            else -> saved
        }
    }

    /** What Save address says once the write is known: the failure when the phone could not keep the setting, so "saved" is never said untrue. */
    fun addressSaveOutcome(address: String, pin: String?, writeFailed: Boolean): String =
        if (writeFailed) SavingTroubleNotice.title else addressSavedAnnouncement(address, pin)

    /** The note Settings shows under the address when the home link is plain. */
    fun linkNotEncryptedText(): String =
        tr("החיבור למחשב לא מוצפן ברשת הביתית. כדי להצפין אותו, סורקים שוב את הקוד מהמחשב.", "The link to the computer isn’t encrypted on the home Wi‑Fi. To encrypt it, scan the code from the computer again.")

    /** Said to a screen reader when Save code is pressed, as the green line that appears is not announced by itself. */
    fun codeSavedText(): String = tr("קוד צימוד שמור בטלפון", "Pairing code saved on the phone")

    /** What a connection test says when the computer's certificate is no longer the one in the QR code. */
    fun pairingChangedText(): String = tr("הצימוד עם המחשב השתנה. סרקו שוב את קוד ה־QR שלו.", "The computer’s pairing changed. Scan its QR code again.")

    /** The headline the caption screen gives a home computer that turned the phone away: the same words Test connection uses. */
    fun rejectionTitle(detail: String?): String = when (detail) {
        DECLINED -> declinedText()
        PAIRING_CHANGED -> pairingChangedText()
        NO_CODE, NO_ADDRESS -> tr("הכתובת או הקוד חסרים", "The address or code is missing")
        else -> tr("המחשב בבית לא קיבל את קוד הצימוד", "The home computer didn’t accept the pairing code")
    }

    /** What the caption screen says while the phone carries on by itself because the home computer turned it away. */
    fun rejectedCoverDetail(detail: String?): String {
        val pause = tr("הקישו כדי להשהות", "Tap to pause")
        return when (detail) {
            DECLINED, PAIRING_CHANGED, NO_CODE -> rejectionTitle(detail) + " · " + pause
            else -> tr("המחשב בבית לא קיבל את קוד הצימוד, ממשיכים בזיהוי שבטלפון · בקשו עזרה ממי שהגדיר את הטלפון", "The home computer didn’t accept the pairing code, so the phone carries on by itself · Ask whoever set up the phone for help") + " · " + pause
        }
    }

    /** No address is saved, or the one saved is no address at all: nothing was ever asked, so the computer may well be fine. */
    fun missingAddress(why: EngineUnavailability?): Boolean =
        why?.kind == EngineUnavailability.Kind.HomeServerUnreachable && why.detail == NO_ADDRESS

    /** What the notice and the caption screen say about a plain ws:// address the phone refuses outside the home network. */
    fun plainAddressRefusedText(): String =
        tr("מחוץ לרשת הביתית צריך להשתמש בכתובת שמתחילה ב־wss://", "Outside the home network, use the address that starts with wss://")

    /**
     * The computer answered, but with an error code or a reply the phone does not understand: it is
     * on and awake, so checking that it is on would send her the wrong way. A retry may still work
     * once the computer's Ozen is restarted, so it is retried like a computer that did not answer.
     */
    fun answeredWrongly(why: EngineUnavailability?): Boolean =
        why?.kind == EngineUnavailability.Kind.HomeServerUnreachable && why.detail.startsWith(ANSWERED_WRONGLY_PREFIX)

    /** Every session on the computer is taken (it keeps sixteen open): it is on and fine, and a try a little later gets a place, so it is retried on the usual schedule like any answer the phone did not expect. */
    fun busy(why: EngineUnavailability?): Boolean =
        why?.kind == EngineUnavailability.Kind.HomeServerUnreachable && why.detail.startsWith(BUSY_PREFIX)

    /** The phone keeps a pairing code but could not open it just now: the computer is not to blame, and a retry usually works. */
    fun codeNotOpened(why: EngineUnavailability?): Boolean =
        why?.kind == EngineUnavailability.Kind.HomeServerUnreachable && why.detail == CODE_NOT_OPENED

    fun codeNotOpenedTitle(): String = tr("הטלפון לא הצליח לפתוח את קוד הצימוד השמור", "The phone couldn’t open its saved pairing code")

    fun codeNotOpenedAdvice(): String = tr("אם זה חוזר, הפעילו מחדש את הטלפון", "If this keeps happening, restart the phone")

    /** What Test connection and the stopped-captions notice say about it, as whole sentences. */
    fun codeNotOpenedText(): String = codeNotOpenedTitle() + ". " + codeNotOpenedAdvice() + "."

    fun busyText(): String = tr("המחשב בבית עסוק עם טלפונים אחרים. אוזן תנסה שוב בעוד רגע.", "The home computer is busy with other phones. Ozen tries again in a moment.")

    /**
     * The computer's model cannot caption the chosen language: restarting it or scanning its code
     * again changes nothing, and a retry asks the same question, so only another language, another
     * engine or a new model on the computer helps.
     */
    fun languageNotCovered(why: EngineUnavailability?): Boolean =
        why?.kind == EngineUnavailability.Kind.HomeServerUnreachable && why.detail == UNSUPPORTED_LANGUAGE

    /** The caption screen's headline for it. */
    fun languageNotCoveredTitle(language: UILanguage): String =
        tr("המחשב בבית לא יכול לתמלל בשפה %1", "The home computer can’t caption %1", listOf(language.spokenName))

    /** What the stopped-captions notice says, which does not know the language. */
    fun languageNotCoveredNoticeText(): String =
        tr("המחשב בבית לא יכול לתמלל את השפה הזאת.", "The home computer can’t caption this language.") + " " + tr("פתחו את אוזן כדי להמשיך.", "Open Ozen to continue.")

    /**
     * A connection that was reset, broken or closed while the secure handshake ran (Wi-Fi drop,
     * computer asleep, server restarting) is not evidence of a mismatch. The type decides
     * (SocketException, EOFException); the system's TLS library also reports such drops as a bare
     * SSLException whose only clue is the text, so the text of those is checked too. A certificate
     * problem anywhere in the chain keeps it a mismatch.
     */
    private fun droppedMidway(chain: List<Throwable>): Boolean {
        if (chain.any { it is java.security.cert.CertificateException || it is javax.net.ssl.SSLPeerUnverifiedException }) return false
        if (chain.any { it is java.net.SocketException || it is java.io.EOFException }) return true
        val markers = listOf("connection reset", "broken pipe", "connection abort", "i/o error during system call", "shut down incorrectly")
        return chain.any { error -> error.message?.lowercase()?.let { text -> markers.any { it in text } } == true }
    }

    /**
     * What the caption screen says while the phone carries on by itself because the computer cannot
     * caption the language; null for any other cause.
     */
    fun languageCoverDetail(detail: String?, language: UILanguage): String? {
        if (detail != UNSUPPORTED_LANGUAGE) return null
        return tr(
            "המחשב בבית לא יכול לתמלל בשפה %1, ממשיכים בזיהוי שבטלפון",
            "The home computer can’t caption %1, so the phone carries on by itself",
            listOf(language.spokenName),
        ) + " · " + tr("הקישו כדי להשהות", "Tap to pause")
    }

    /** What the caption screen, the cover line and the notice say about a computer that answered wrongly. */
    fun answeredWronglyText(detail: String? = null): String =
        if (detail != null && detail.startsWith(SECURE_MISMATCH_PREFIX)) secureMismatchText() else if (detail != null && detail.startsWith(BUSY_PREFIX)) busyText() else tr("המחשב ענה, אבל לא כפי שאוזן ציפתה. הפעילו מחדש את אוזן במחשב, או סרקו שוב את קוד ה־QR שלו.", "The computer answered, but not as Ozen expected. Restart Ozen on the computer, or scan its QR code again.")

    /** The computer answered, but the secure connection did not match or something else answers on its port: it is on, so checking the power would send her the wrong way. */
    fun secureMismatchText(): String =
        tr(
            "המחשב ענה, אבל החיבור המאובטח לא תאם, או שמשהו אחר עונה בפורט הזה. בדקו את מספר הפורט בהגדרות המחשב בבית, או סרקו שוב את קוד ה־QR שלו.",
            "The computer answered, but the secure connection didn’t match, or something else is answering on that port. Check the port number in the home computer settings, or scan its QR code again.",
        )

    /**
     * What a connection error means for the home computer: a failed secure handshake, a reply that
     * is not a WebSocket answer, or an HTTP refusal of the upgrade all mean something answered on
     * that port, so the computer is on. Anything else (no route, refused, timed out, name not
     * found) stays "unreachable".
     */
    fun connectionFailure(error: Throwable, prefix: String = ""): EngineUnavailability {
        if (error is HomeQuestion) {
            return if (error.pending) EngineUnavailability.homeServerUnreachable(WAITING_APPROVAL)
            else EngineUnavailability.homeServerRejected(DECLINED)
        }
        val chain = generateSequence(error) { it.cause }.toList()
        val timedOut = chain.any { it is java.net.SocketTimeoutException || it is java.net.ConnectException || it is java.net.UnknownHostException }
        val answered = chain.any { it is SocketRefused || it is NotAWebSocketAnswer } ||
            (!timedOut && !droppedMidway(chain) && chain.any { it is javax.net.ssl.SSLException })
        return EngineUnavailability.homeServerUnreachable(if (answered) "$SECURE_MISMATCH_PREFIX$error" else "$prefix$error")
    }

    /**
     * What the caption screen says while the phone carries on by itself because the address never
     * allowed asking the computer, or the computer answered wrongly; null for a computer that
     * simply did not answer.
     */
    fun addressCoverDetail(detail: String?): String? {
        val pause = tr("הקישו כדי להשהות", "Tap to pause")
        return when {
            detail == WAITING_APPROVAL -> waitingText() + " · " + pause
            detail == NO_ADDRESS -> rejectionTitle(NO_ADDRESS) + " · " + pause
            detail == NEEDS_ENCRYPTION -> plainAddressRefusedText() + " · " + pause
            detail != null && detail.startsWith(ANSWERED_WRONGLY_PREFIX) -> answeredWronglyText(detail) + " · " + pause
            else -> null
        }
    }

    /**
     * What a connection test that got no answer says. Paired at home, the
     * saved address is often one only the home Wi‑Fi reaches; tested away
     * from home it never answers, and "check that the computer is on" sent
     * her to a computer that was fine.
     */
    fun unreachableText(address: String): String {
        val base = if (homeWiFiOnly(address)) {
            tr("אין תשובה מהמחשב. הכתובת הזאת עובדת רק ב־Wi‑Fi של הבית. בבית, בדקו שהמחשב דלוק ולא במצב שינה. מחוץ לבית, השתמשו בכתובת שמתחילה ב־wss://", "No answer from the computer. This address works only on the home Wi‑Fi. At home, check that the computer is on and awake. Away from home, use the address that starts with wss://")
        } else {
            tr("אין תשובה מהמחשב. בדקו שהוא דלוק, לא במצב שינה ומחובר לאינטרנט.", "No answer from the computer. Check that it’s on, awake (not asleep) and connected to the internet.")
        }
        return base + " " + tr("אם עבר לרשת חדשה, סרקו שוב את קוד ה־QR שלו.", "If it moved to a new network, scan its QR code again.")
    }

    /** The same, when the tap opens the backup settings instead of retrying. */
    fun unreachableBackupDetail(): String =
        tr("בדקו שהמחשב דלוק ומחובר. אם עבר לרשת חדשה, סרקו שוב את קוד ה־QR שלו · הקישו כדי להוסיף גיבוי בטלפון", "Check that the computer is on and connected. If it moved to a new network, scan its QR code again · Tap to add a backup on the phone")

    /**
     * What the banner says when the phone could not reach the computer and
     * a retry is on offer. A computer that got a new address looks the
     * same as one that is off; only scanning its QR code again fixes that.
     */
    fun unreachableDetail(): String =
        tr("בדקו שהמחשב דלוק ומחובר. אם עבר לרשת חדשה, סרקו שוב את קוד ה־QR שלו · הקישו כדי לנסות שוב", "Check that the computer is on and connected. If it moved to a new network, scan its QR code again · Tap to try again")

    /**
     * "192.168.1.20", "grandma-pc:8765", "ws://..." or "wss://..." all work;
     * a bare host gets the default port and plain `ws`. Unencrypted audio
     * may only go to a computer on the home network or the family's
     * tailnet: plain `ws` to one out on the internet (a typo such as
     * 192.186... for 192.168...) would carry the pairing code, the names list
     * and the sound in the clear, so it is no address at all.
     */
    fun url(address: String): URI? {
        val url = parsedURL(address) ?: return null
        return if (url.scheme?.lowercase(Locale.ROOT) == "wss" || isPrivate(hostOf(url) ?: "")) url else null
    }

    /**
     * A home-network address still on the plain port because the pairing
     * came with no certificate pin (a pairing from before the link was
     * encrypted): Settings tells her to scan the computer's code again.
     */
    fun homeLinkIsPlain(address: String, pin: String?): Boolean {
        if (pin != null) return false
        val url = parsedURL(address) ?: return false
        return url.scheme?.lowercase(Locale.ROOT) == "ws" && isPrivate(hostOf(url) ?: "")
    }

    /**
     * Refused by [url] only for being plain `ws` out on the internet, so
     * Settings can say to use the wss:// address instead of that it doesn't
     * look like an address.
     */
    fun needsEncryptedAddress(address: String): Boolean = parsedURL(address) != null && url(address) == null

    /**
     * Captions stopped by such an address: a retry asks with the same one,
     * so only a new address in Settings helps, and the computer itself may
     * well be on.
     */
    fun refusedPlainAddress(why: EngineUnavailability?): Boolean =
        why?.kind == EngineUnavailability.Kind.HomeServerUnreachable && why.detail == NEEDS_ENCRYPTION

    private fun parsedURL(address: String): URI? {
        val trimmed = homeServerTrimmed(address)
        if (trimmed.isEmpty() || trimmed.contains(" ")) return null
        // "wss://wss://...", an address pasted into one already there, would
        // otherwise pass with the host "wss" and only ever fail to connect.
        if (trimmed.split("://").size > 2) return null
        var withScheme = if (trimmed.contains("://")) trimmed else "ws://$trimmed"
        // Tailscale and browsers show the home computer as https://; the
        // same server answers there as wss://.
        if (withScheme.lowercase(Locale.ROOT).startsWith("https://")) withScheme = "wss://" + withScheme.substring(8)
        val separator = withScheme.indexOf("://")
        val scheme = withScheme.substring(0, separator)
        if (scheme.lowercase(Locale.ROOT) != "ws" && scheme.lowercase(Locale.ROOT) != "wss") return null
        val afterScheme = withScheme.substring(separator + 3)
        val authorityEnd = afterScheme.indexOfFirst { it == '/' || it == '?' || it == '#' }.let { if (it < 0) afterScheme.length else it }
        val authority = afterScheme.substring(0, authorityEnd)
        val rest = afterScheme.substring(authorityEnd)
        val at = authority.lastIndexOf('@')
        val userInfo = authority.substring(0, at + 1)
        val hostAndPort = authority.substring(at + 1)
        val host: String
        var port: String?
        if (hostAndPort.startsWith("[")) {
            val close = hostAndPort.indexOf(']')
            if (close < 0) return null
            host = hostAndPort.substring(0, close + 1)
            val after = hostAndPort.substring(close + 1)
            port = when {
                after.isEmpty() -> null
                after.startsWith(":") -> after.substring(1)
                else -> return null
            }
            if (host.length == 2) return null
        } else {
            val colon = hostAndPort.indexOf(':')
            host = if (colon < 0) hostAndPort else hostAndPort.substring(0, colon)
            port = if (colon < 0) null else hostAndPort.substring(colon + 1)
            if (host.isEmpty()) return null
        }
        if (port != null && port.isEmpty()) port = null
        if (port != null && (!port.all { it in '0'..'9' } || port.toIntOrNull() == null)) return null
        if (port == null && !trimmed.contains("://")) port = DEFAULT_PORT.toString()
        val asciiHost = if (host.startsWith("[") || host.all { it.code < 0x80 }) {
            host
        } else {
            try {
                IDN.toASCII(host, IDN.ALLOW_UNASSIGNED)
            } catch (_: IllegalArgumentException) {
                return null
            }
        }
        val text = scheme + "://" + userInfo + asciiHost + (if (port != null) ":$port" else "") + rest
        return try {
            URI(text)
        } catch (_: URISyntaxException) {
            null
        }
    }

    /**
     * `purpose` is "check" for a connection test that closes straight
     * after `ready`, "captions" for a stream; `client` names the app build
     * and system, so the server's log shows which phone came by and why.
     */
    fun hello(
        token: String,
        languageCode: String,
        vocabulary: List<String>,
        purpose: String = "captions",
        client: String = "",
        beam: Int? = null,
    ): String {
        val fields = TreeMap<String, JsonElement>()
        fields["type"] = JsonPrimitive("hello")
        fields["version"] = JsonPrimitive(PROTOCOL_VERSION)
        fields["token"] = JsonPrimitive(token)
        fields["language"] = JsonPrimitive(languageCode)
        fields["vocabulary"] = JsonArray(vocabulary.map { JsonPrimitive(it) })
        fields["purpose"] = JsonPrimitive(purpose)
        fields["client"] = JsonPrimitive(client)
        if (beam != null) fields["beam"] = JsonPrimitive(beam)
        return encode(fields)
    }

    fun vocabularyUpdate(terms: List<String>): String =
        encode(mapOf("type" to JsonPrimitive("vocabulary"), "terms" to JsonArray(terms.map { JsonPrimitive(it) })))

    /**
     * A diagnostics report for the server to keep, so whoever looks after
     * the phone can read it on the computer without her sharing anything.
     */
    fun report(text: String): String = encode(mapOf("type" to JsonPrimitive("report"), "text" to JsonPrimitive(text)))

    /**
     * Clipped to the 16-bit range; the server wants the raw level, since
     * its speech detector is tuned on the same quiet measurement-mode
     * audio the phone's is.
     */
    fun pcm16(samples: FloatArray): ByteArray {
        val data = ByteArray(samples.size * 2)
        for ((index, sample) in samples.withIndex()) {
            val value = (maxOf(-1f, minOf(1f, if (sample.isFinite()) sample else 0f)) * 32767f).toInt()
            data[index * 2] = (value and 0xFF).toByte()
            data[index * 2 + 1] = ((value shr 8) and 0xFF).toByte()
        }
        return data
    }

    private fun encode(fields: Map<String, JsonElement>): String =
        JsonObject(TreeMap(fields)).toString().replace("/", "\\/")

    private fun asciiInteger(text: String): Int? {
        val digits = if (text.startsWith("+") || text.startsWith("-")) text.substring(1) else text
        if (digits.isEmpty() || !digits.all { it in '0'..'9' }) return null
        return text.toIntOrNull()
    }
}

/**
 * The link a home server's pairing page shows as a QR code:
 * `ozen://pair?address=wss://...&code=...`. The phone's camera opens it in
 * the app, which asks before using it: a link like this points the
 * microphone at whatever computer it names.
 */
class HomeServerPairing private constructor(val address: String, val code: String, val pin: String? = null) {
    /** The computer's name as a person would recognise it: its host. */
    val computerName: String
        get() = HomeServer.url(address)?.let { hostOf(it) } ?: address

    val isOutsideHome: Boolean
        get() {
            val host = HomeServer.url(address)?.let { hostOf(it) } ?: ""
            return host.isEmpty() || host.contains('%') || !HomeServer.isPrivate(host)
        }

    /**
     * Anyone can make a link, so one pairs only over encryption, and with
     * the computer's own certificate checked when it is on the home
     * network. A .ts.net or internet name has a real certificate instead,
     * and a pin on an internet name is refused. "@" and "%" could make the address look
     * like a different computer than the one the phone connects to.
     */
    val linkMayPair: Boolean
        get() {
            if (address.contains('@') || address.contains('%')) return false
            val url = HomeServer.url(address) ?: return false
            val host = hostOf(url)?.lowercase(Locale.ROOT) ?: return false
            if (url.scheme?.lowercase(Locale.ROOT) != "wss") return false
            if (pin != null) return HomeServer.isPrivate(host)
            return host.endsWith(".ts.net") || !HomeServer.isPrivate(host)
        }

    /** Without a pin nothing ties the name to a computer at home (anyone can name a .ts.net computer), so the warning is the internet one. */
    fun confirmationText(language: UILanguage = Localization.language): String =
        if (isOutsideHome || pin == null || computerName.endsWith(".ts.net", ignoreCase = true)) {
            val shown = if (language.isRightToLeft) "\u2066$address\u2069" else address
            tr(
                "המחשב הזה לא ברשת הביתית שלכם: קול השיחות שלכם יישלח דרך האינטרנט אל %1. התחברו רק אם הגדרתם את המחשב הזה בעצמכם.",
                "This computer is not on your home network: the sound of your conversations would go over the internet to %1. Only connect if you set this computer up yourself.",
                listOf(shown),
                language,
            )
        } else {
            tr(
                "הקישור הזה שולח את הקול למחשב %1, שיוצר ממנו את הכתוביות. התחברו רק אם סרקתם אותו עכשיו בדף הצימוד של מחשב שלכם או של המשפחה, והדף מציג את אותו השם.",
                "This link sends the sound for captions to the computer %1. Only connect if you just scanned it on the pairing page of your own or your family’s computer, and that page shows the same name.",
                listOf(computerName),
                language,
            )
        }

    val url: URI
        get() = URI(
            "$SCHEME://pair?address=${queryEncoded(address)}&code=${queryEncoded(code)}" + (pin?.let { "&pin=${queryEncoded(it)}" } ?: ""),
        )

    override fun equals(other: Any?): Boolean =
        other is HomeServerPairing && other.address == address && other.code == code && other.pin == pin

    override fun hashCode(): Int = 31 * (31 * address.hashCode() + code.hashCode()) + (pin?.hashCode() ?: 0)

    override fun toString(): String = "HomeServerPairing(address=$address, code=$code, pin=$pin)"

    companion object {
        const val SCHEME = "ozen"

        operator fun invoke(address: String, code: String, pin: String? = null): HomeServerPairing? {
            if (pin != null && !CertificatePin.shape.matches(pin)) return null
            val trimmedAddress = homeServerTrimmed(address)
            val trimmedCode = homeServerTrimmed(code)
            val url = HomeServer.url(trimmedAddress)
            if (url == null || trimmedCode.isEmpty() || graphemes(trimmedCode).size > 200) return null
            // A pin is for an encrypted link: with a plain ws:// address it would protect nothing
            // and only hide the note that the link isn't encrypted.
            if (pin != null && url.scheme?.lowercase(Locale.ROOT) != "wss") return null
            if (graphemes(trimmedCode).any { homeServerIsWhiteSpace(it.codePointAt(0)) }) return null
            return HomeServerPairing(trimmedAddress, trimmedCode, pin)
        }

        /**
         * Meant as a pairing link, whether or not it survived the trip: a
         * damaged one has to be reported, not silently ignored.
         */
        fun isPairingLink(url: URI): Boolean {
            if (url.scheme?.lowercase(Locale.ROOT) != SCHEME) return false
            // "ozen:pair?...": the "//" lost on the way leaves no host at all.
            val host = hostOf(url)
            return host?.lowercase(Locale.ROOT) == "pair" || (host == null && url.toString().lowercase(Locale.ROOT).startsWith("$SCHEME:pair"))
        }

        /** A link that lost its "//" on the way ("ozen:pair?address=...") still pairs, as on the iPhone. */
        fun from(url: URI): HomeServerPairing? = fields(url)?.takeIf { it.linkMayPair }

        /** A whole pairing link turned down for where it points, which the phone has to say instead of calling it garbled. */
        fun isRefusedLink(url: URI): Boolean = fields(url)?.linkMayPair == false

        private fun fields(url: URI): HomeServerPairing? {
            if (url.scheme?.lowercase(Locale.ROOT) != SCHEME) return null
            val host = hostOf(url)
            val query = when {
                host?.lowercase(Locale.ROOT) == "pair" -> url.rawQuery
                host == null && url.isOpaque -> url.rawSchemeSpecificPart.takeIf { part ->
                    part.substringBefore('?').lowercase(Locale.ROOT) in setOf("pair", "pair/") && part.contains('?')
                }?.substringAfter('?')
                else -> null
            }
            val items = (query ?: return null).split("&").map { pair ->
                val parts = pair.split("=", limit = 2)
                percentDecoded(parts[0]) to parts.getOrNull(1)?.let { percentDecoded(it) }
            }
            val address = items.firstOrNull { it.first == "address" }?.second ?: return null
            val code = items.firstOrNull { it.first == "code" }?.second ?: return null
            val pinGiven = items.any { it.first == "pin" }
            val pin = items.firstOrNull { it.first == "pin" }?.second
            if (pinGiven && pin == null) return null
            return invoke(address, code, pin)
        }

        fun refusedLinkTitle(language: UILanguage = Localization.language): String =
            tr("אוזן לא השתמשה בקישור הזה", "Ozen didn’t use this link", language)

        fun refusedLinkText(language: UILanguage = Localization.language): String =
            tr(
                "הקישור הזה לא מוביל לחיבור מוצפן ובטוח, ולכן אוזן לא השתמשה בו. אם המחשב הוא שלכם, עדכנו בו את אוזן וסרקו שוב את הקוד שלו.",
                "This link doesn’t lead to a safely encrypted connection, so Ozen didn’t use it. If the computer is yours, update Ozen on it and scan its code again.",
                language,
            ) + "\n\n" + tr(
                "אפשר גם להקליד את הכתובת ואת הקוד שמופיעים מתחת לריבוע: בהגדרות, בוחרים ״המחשב בבית״ תחת ״מנוע תמלול״ וממלאים את שתי התיבות.",
                "You can also type in the address and code shown under the square: in Settings, choose “Home computer” under “Transcription engine” and fill in both boxes.",
                language,
            )

        private fun graphemes(text: String): List<String> {
            val breaks = BreakIterator.getCharacterInstance(Locale.ROOT)
            breaks.setText(text)
            val found = ArrayList<String>()
            var start = breaks.first()
            var end = breaks.next()
            while (end != BreakIterator.DONE) {
                found.add(text.substring(start, end))
                start = end
                end = breaks.next()
            }
            return found
        }

        private fun percentDecoded(text: String): String = URLDecoder.decode(text.replace("+", "%2B"), "UTF-8")

        private fun queryEncoded(value: String): String = buildString {
            for (byte in value.toByteArray(Charsets.UTF_8)) {
                val unit = byte.toInt() and 0xFF
                val plain = unit < 0x80 && (unit.toChar().isLetterOrDigit() || unit.toChar() in "-._~!$'()*,/:;?@")
                if (plain) append(unit.toChar()) else append("%%%02X".format(unit))
            }
        }
    }
}

/** The answer to "Test connection" in the home computer's settings. */
sealed class HomeServerCheck {
    data class Connected(val milliseconds: Int) : HomeServerCheck()

    data object Declined : HomeServerCheck()

    data object CodeRefused : HomeServerCheck()

    data object PairingChanged : HomeServerCheck()

    data object Unreachable : HomeServerCheck()

    data object NotSetUp : HomeServerCheck()

    data object NeedsEncryptedAddress : HomeServerCheck()

    data object AnsweredWrongly : HomeServerCheck()

    data object Busy : HomeServerCheck()

    data object CodeNotOpened : HomeServerCheck()

    data object SecureMismatch : HomeServerCheck()

    data object LanguageNotCovered : HomeServerCheck()

    companion object {
        fun of(availability: EngineAvailability, seconds: Double): HomeServerCheck = when (availability) {
            is EngineAvailability.Available -> Connected(maxOf(0, rounded(seconds * 1000)))
            is EngineAvailability.Unavailable -> when (availability.why.kind) {
                EngineUnavailability.Kind.HomeServerRejected ->
                    when (availability.why.detail) {
                        HomeServer.NO_CODE -> NotSetUp
                        HomeServer.DECLINED -> Declined
                        HomeServer.PAIRING_CHANGED -> PairingChanged
                        else -> CodeRefused
                    }
                EngineUnavailability.Kind.HomeServerUnreachable -> when (availability.why.detail) {
                    HomeServer.NO_ADDRESS -> NotSetUp
                    HomeServer.NEEDS_ENCRYPTION -> NeedsEncryptedAddress
                    HomeServer.UNSUPPORTED_LANGUAGE -> LanguageNotCovered
                    HomeServer.CODE_NOT_OPENED -> CodeNotOpened
                    else -> when {
                        availability.why.detail.startsWith(HomeServer.SECURE_MISMATCH_PREFIX) -> SecureMismatch
                        availability.why.detail.startsWith(HomeServer.BUSY_PREFIX) -> Busy
                        availability.why.detail.startsWith(HomeServer.ANSWERED_WRONGLY_PREFIX) -> AnsweredWrongly
                        else -> Unreachable
                    }
                }
                else -> Unreachable
            }
        }

        private fun rounded(value: Double): Int =
            (if (value < 0) -Math.floor(-value + 0.5) else Math.floor(value + 0.5)).toInt()
    }
}

sealed class HomeServerMessage {
    data class Ready(val model: String, val release: String? = null) : HomeServerMessage()

    data class Refused(val code: String, val detail: String) : HomeServerMessage()

    data class ReportSaved(val name: String) : HomeServerMessage()

    data object Skipped : HomeServerMessage()

    data class Text(
        val utterance: Long,
        val text: String,
        val isFinal: Boolean,
        val confidence: Float?,
        val segments: List<WhisperSegmentSummary>?,
        val endSample: Int? = null,
        val startSample: Int? = null,
        val cutOff: Boolean = false,
        val forcedCut: Boolean = false,
    ) : HomeServerMessage()

    companion object {
        fun parse(json: String): HomeServerMessage? {
            val root = try {
                Json.parseToJsonElement(json) as? JsonObject
            } catch (_: SerializationException) {
                null
            } catch (_: IllegalArgumentException) {
                null
            } ?: return null
            val type = text(root["type"]) ?: return null
            return when (type) {
                "ready" -> Ready(text(root["model"]) ?: "", text(root["server"]))
                "error" -> Refused(text(root["code"]) ?: "", text(root["detail"]) ?: "")
                "skipped" -> Skipped
                "report_saved" -> ReportSaved(text(root["name"]) ?: "")
                "text" -> {
                    val utterance = integer(root["utterance"]) ?: return null
                    val said = text(root["text"]) ?: return null
                    val isFinal = boolean(root["final"]) ?: return null
                    val end = number(root["end_s"])?.times(RecognitionRequestPolicy.SAMPLE_RATE)
                        ?.takeIf { it.isFinite() && it in 1.0..Int.MAX_VALUE.toDouble() }?.roundToInt()
                    val start = number(root["start_s"])?.times(RecognitionRequestPolicy.SAMPLE_RATE)
                        ?.takeIf { it.isFinite() && it in 0.0..Int.MAX_VALUE.toDouble() }?.roundToInt()
                    val validEnd = end?.takeIf { "start_s" !in root || (start != null && start < it) }
                    Text(
                        utterance, said, isFinal, number(root["confidence"])?.toFloat(), segments(root["segments"]),
                        validEnd, start, isFinal && boolean(root["cut_off"]) == true, boolean(root["forced_cut"]) == true,
                    )
                }
                else -> null
            }
        }

        private fun segments(element: JsonElement?): List<WhisperSegmentSummary>? {
            val list = element as? JsonArray ?: return null
            if (list.any { it !is JsonObject }) return null
            return list.mapNotNull { entry ->
                val segment = entry as JsonObject
                val said = text(segment["text"]) ?: return@mapNotNull null
                WhisperSegmentSummary(
                    text = said,
                    noSpeechProb = number(segment["no_speech"])?.toFloat() ?: 0f,
                    avgLogprob = number(segment["logprob"])?.toFloat() ?: 0f,
                    compressionRatio = number(segment["compression"])?.toFloat() ?: 1f,
                )
            }
        }

        private fun text(element: JsonElement?): String? {
            val primitive = element as? JsonPrimitive ?: return null
            return if (primitive.isString) primitive.content else null
        }

        private fun boolean(element: JsonElement?): Boolean? {
            val primitive = element as? JsonPrimitive ?: return null
            if (element is JsonNull || primitive.isString) return null
            return when (primitive.content) {
                "true" -> true
                "false" -> false
                else -> null
            }
        }

        private fun number(element: JsonElement?): Double? {
            val primitive = element as? JsonPrimitive ?: return null
            if (element is JsonNull || primitive.isString) return null
            return primitive.content.toDoubleOrNull()
        }

        private fun integer(element: JsonElement?): Long? {
            val value = number(element) ?: return null
            (element as JsonPrimitive).content.toLongOrNull()?.let { return it }
            return if (value == Math.rint(value) && value >= Long.MIN_VALUE.toDouble() && value < Long.MAX_VALUE.toDouble()) value.toLong() else null
        }
    }
}

/**
 * What a socket's receive throws when the other side closed the
 * connection with a code, so a cloud service's reason can be read.
 */
data class SocketClosed(val code: Int, val reason: String) : Exception("closed with $code")

/**
 * What a socket throws when the server answered the request to open it
 * with an HTTP status instead of opening the connection.
 */
data class SocketRefused(val status: Int) : Exception("refused with $status")

/** What a socket throws when the far end's answer to the request to open it is not a WebSocket answer. */
class NotAWebSocketAnswer(message: String) : java.io.IOException(message)

/**
 * One open connection to the server. The real one is supplied by the
 * app; tests script a fake. Every call suspends and ends early when the
 * calling coroutine is cancelled.
 */
interface HomeServerSocket {
    suspend fun send(text: String)

    suspend fun send(data: ByteArray)

    /**
     * The next text frame; throws once the connection is closed, as
     * [SocketClosed] when the other side gave a code.
     */
    suspend fun receive(): String

    val framesWaiting: Boolean get() = false

    /**
     * Returns once the connection is open, so a send goes out at once
     * rather than waiting for the opening; throws if the opening fails.
     */
    suspend fun opened() {}

    /**
     * Returns when the server answers a ping; throws if the connection
     * closes first.
     */
    suspend fun ping()

    suspend fun close()
}

interface HomeServerConnecting {
    suspend fun open(url: URI): HomeServerSocket

    /**
     * A connection that trusts one certificate only, the one whose
     * fingerprint is [certificatePin] (see [CertificatePin]). A connector
     * that cannot check it must not connect, so the default refuses.
     */
    suspend fun openPinned(url: URI, certificatePin: String): HomeServerSocket =
        throw UnsupportedOperationException("this connector cannot pin a certificate")
}

/**
 * Opens a connection that has to carry headers when it opens, such as a
 * cloud service's key (see `CloudStreamEngine`).
 */
interface CloudSocketConnecting {
    suspend fun open(url: URI, headers: Map<String, String>): HomeServerSocket
}

private fun hostOf(url: URI): String? {
    val authority = url.rawAuthority ?: return null
    val hostAndPort = authority.substringAfterLast('@')
    if (hostAndPort.startsWith("[")) {
        val close = hostAndPort.indexOf(']')
        return if (close < 0) null else hostAndPort.substring(1, close)
    }
    return hostAndPort.substringBefore(':').ifEmpty { null }
}

private fun homeServerIsSpaceOrNewline(codePoint: Int): Boolean =
    when (Character.getType(codePoint).toByte()) {
        Character.SPACE_SEPARATOR, Character.LINE_SEPARATOR, Character.PARAGRAPH_SEPARATOR -> true
        else -> codePoint in 0x09..0x0D || codePoint == 0x85
    }

private fun homeServerIsWhiteSpace(codePoint: Int): Boolean =
    codePoint in 0x09..0x0D || codePoint == 0x20 || codePoint == 0x85 || codePoint == 0xA0 || codePoint == 0x1680 ||
        codePoint in 0x2000..0x200A || codePoint == 0x2028 || codePoint == 0x2029 || codePoint == 0x202F ||
        codePoint == 0x205F || codePoint == 0x3000

private fun homeServerTrimmed(text: String): String {
    val scalars = text.codePoints().toArray()
    var from = 0
    var to = scalars.size
    while (from < to && homeServerIsSpaceOrNewline(scalars[from])) from++
    while (to > from && homeServerIsSpaceOrNewline(scalars[to - 1])) to--
    return String(scalars, from, to - from)
}
