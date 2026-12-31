package com.arbelonson.ozen.core

import java.io.File
import java.net.URI
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put

private fun repositoryFile(path: String): File =
    File(File(assertNotNull(System.getProperty("ozen.fixtures"))).parentFile.parentFile, path)

class HomeServerTest {
    @Test
    fun `the setup link in the app is a file every release publishes, and that file fetches the server zip the release makes`() {
        val release = repositoryFile(".github/workflows/release.yml").readText(Charsets.UTF_8)
        val launcher = repositoryFile("server/${HomeServer.SETUP_FILE_NAME}").readText(Charsets.UTF_8)
        assertEquals(HomeServer.SETUP_FILE_NAME, HomeServer.setupDownload.path.substringAfterLast('/'))
        assertEquals("https://github.com/arbelonson-source/ozen/releases/latest/download/Ozen-Home-Setup.cmd", HomeServer.setupDownload.toString())
        assertTrue(release.contains("bash scripts/stamp-home-setup.sh server/${HomeServer.SETUP_FILE_NAME} \"\$TAG\" ozen-home-server.zip ${HomeServer.SETUP_FILE_NAME}"))
        assertTrue(release.contains("gh release create \"\$TAG\" Ozen.ipa ozen-home-server.zip ${HomeServer.SETUP_FILE_NAME}"))
        assertTrue(release.contains("zip -q ../ozen-home-server.zip") && release.contains("setup-windows.ps1"))
        assertTrue(launcher.contains("/releases/latest/download/ozen-home-server.zip"))
        assertTrue(launcher.contains("setup-windows.ps1"))
        val setup = repositoryFile("server/setup-windows.ps1").readText(Charsets.UTF_8)
        assertTrue(launcher.codePoints().allMatch { it < 128 })
        assertTrue(setup.codePoints().allMatch { it < 128 })
    }

    @Test
    fun `an address without a scheme gets ws and the default port, a given port or wss is kept, nonsense is refused`() {
        assertEquals("ws://10.0.0.5:8765", HomeServer.url("10.0.0.5")?.toString())
        assertEquals("ws://grandma-pc:9000", HomeServer.url(" grandma-pc:9000 ")?.toString())
        assertEquals("wss://captions.example.org/ozen", HomeServer.url("wss://captions.example.org/ozen")?.toString())
        assertNull(HomeServer.url("http://10.0.0.5"))
        assertEquals("wss://desktop.tail0example.ts.net", HomeServer.url("https://desktop.tail0example.ts.net")?.toString())
        assertEquals("wss://captions.example.org/ozen", HomeServer.url("HTTPS://captions.example.org/ozen")?.toString())
        assertNotNull(HomeServerPairing("https://captions.example.org", "example-code-123"))
        assertNull(HomeServer.url("https://wss://desktop.tail0example.ts.net"))
        assertNull(HomeServer.url(""))
        assertNull(HomeServer.url("two words"))
    }

    @Test
    fun `a failed test with an address only the home Wi-Fi reaches says so, instead of sending her to check the computer`() {
        Localization.withLanguage(UILanguage.English) {
            for (typed in listOf("192.168.1.20", "ws://10.0.0.5:8765", "wss://172.20.1.4:8765", "grandma-pc.local", "169.254.3.4")) {
                assertTrue(HomeServer.homeWiFiOnly(typed), typed)
                assertTrue(HomeServer.unreachableText(typed).contains("works only on the home Wi‑Fi"), typed)
            }
            for (typed in listOf("100.64.0.7", "pc.tail0example.ts.net", "wss://example.org", "grandma-pc", "203.0.113.5", "172.32.0.1", "", "two words")) {
                assertFalse(HomeServer.homeWiFiOnly(typed), typed)
                assertTrue(HomeServer.unreachableText(typed).startsWith("No answer from the computer. Check that it’s on"), typed)
            }
        }
        assertTrue(HomeServer.unreachableText("192.168.1.20").contains("עובדת רק ב־Wi‑Fi של הבית"))
    }

    @Test
    fun `when the computer cannot be reached both texts say to scan its QR code again`() {
        Localization.withLanguage(UILanguage.English) {
            val moved = "If it moved to a new network, scan its QR code again"
            val banner = HomeServer.unreachableDetail()
            assertTrue(banner.contains(moved))
            assertTrue(banner.endsWith("Tap to try again"))
            assertFalse(banner.contains("Local Network"))
            val backup = HomeServer.unreachableBackupDetail()
            assertTrue(backup.contains(moved) && backup.endsWith("Tap to add a backup on the phone"))
            for (typed in listOf("192.168.1.20", "203.0.113.5")) {
                assertTrue(HomeServer.unreachableText(typed).contains(moved), typed)
            }
        }
        assertTrue(HomeServer.unreachableDetail().contains("קוד ה־QR"))
    }

    @Test
    fun `a typed address out on the internet must be wss, plain ws would carry the pairing code, the names and the sound unencrypted`() = runTest {
        for (typed in listOf("203.0.113.5", "192.186.1.20", "ws://captions.example.org:8765")) {
            assertNull(HomeServer.url(typed), typed)
            assertTrue(HomeServer.needsEncryptedAddress(typed), typed)
            assertNull(HomeServer.unsavedAddress(typed, ""), typed)
        }
        for (typed in listOf("wss://203.0.113.5:8765", "ws://100.64.0.7:8765", "grandma-pc.local", "10.0.0.5", "two words", "")) {
            assertFalse(HomeServer.needsEncryptedAddress(typed), typed)
        }
        assertNotNull(HomeServer.url("wss://203.0.113.5:8765"))
        assertEquals("ws://grandma-pc.local:8765", HomeServer.url("grandma-pc.local")?.toString())
        val socket = ScriptedSocket(SCRIPTED_READY, timeSource = testScheduler.timeSource)
        val check = HomeServerEngine(
            address = "203.0.113.5",
            token = { "1234" },
            connector = ScriptedConnector(socket),
            handshakeSeconds = 1.0,
            client = "Ozen 36, iOS 18.2",
            timeSource = testScheduler.timeSource,
        ).checkAvailability("he")
        assertEquals(HomeServerCheck.NeedsEncryptedAddress, HomeServerCheck.of(check, 0.0))
        assertTrue(socket.sentTexts.isEmpty())
    }

    @Test
    fun `an address pasted into one already there is refused, not saved with the host wss`() {
        assertNull(HomeServer.url("wss://wss://desktop.tail.ts.net"))
        assertNull(HomeServer.url("wss://10.0.0.5wss://10.0.0.5"))
        assertNull(HomeServer.unsavedAddress("wss://wss://desktop.tail.ts.net", ""))
        assertNotNull(HomeServer.url("wss://desktop.tail.ts.net"))
    }

    @Test
    fun `a pairing link from the QR code gives the address and code, anything else is refused`() {
        val link = URI("ozen://pair?address=wss://desktop.tail.ts.net&code=example-code-123")
        val pairing = assertNotNull(HomeServerPairing.from(link))
        assertEquals("wss://desktop.tail.ts.net", pairing.address)
        assertEquals("example-code-123", pairing.code)
        assertEquals("desktop.tail.ts.net", pairing.computerName)
        assertEquals(pairing, HomeServerPairing.from(pairing.url))

        val encoded = URI("ozen://pair?address=wss%3A%2F%2Fdesktop.tail.ts.net%3A8765&code=a%2Bb")
        assertEquals("wss://desktop.tail.ts.net:8765", HomeServerPairing.from(encoded)?.address)
        assertEquals("a+b", HomeServerPairing.from(encoded)?.code)

        for (bad in listOf(
            "https://pair?address=wss://x.net&code=abc",
            "ozen://settings?address=wss://x.net&code=abc",
            "ozen://pair?address=http://x.net&code=abc",
            "ozen://pair?address=wss://x.net",
            "ozen://pair?address=wss://x.net&code=",
            "ozen://pair?code=abc",
        )) {
            assertNull(HomeServerPairing.from(URI(bad)), bad)
        }
        assertNull(HomeServerPairing("10.0.0.5", "two words"))

        for (home in listOf(
            "ws://192.168.1.20:8765", "10.0.0.5", "ws://172.20.1.2:8765", "ws://100.64.0.7:8765", "ws://desktop:8765",
            "ws://grandma-pc.local:8765", "ws://nas.lan:8765", "ws://pc.home.arpa:8765", "ws://desktop.tail0example.ts.net:8765",
        )) {
            assertNotNull(HomeServerPairing(home, "abc"), home)
        }
        for (away in listOf("ws://203.0.113.9:8765", "ws://evil.example.com:8765", "8.8.8.8", "ws://172.32.0.1:8765", "ws://100.128.0.1:8765")) {
            assertNull(HomeServerPairing(away, "abc"), away)
        }
        assertNotNull(HomeServerPairing("wss://captions.example.com", "abc"))

        assertTrue(HomeServerPairing.isPairingLink(link))
        assertTrue(HomeServerPairing.isPairingLink(URI("OZEN://Pair?code=")))
        assertFalse(HomeServerPairing.isPairingLink(URI("ozen://settings?address=wss://x.net&code=abc")))
        assertFalse(HomeServerPairing.isPairingLink(URI("https://pair?address=wss://x.net&code=abc")))
    }

    @Test
    fun `an internet address written as one number or with zero-padded parts is not taken for a computer at home`() {
        for (away in listOf(
            "ws://3405803785:8765",
            "ws://0xcb007109:8765",
            "ws://0XCB007109:8765",
            "ws://010.010.010.010:8765",
            "ws://0127.0.0.1:8765",
            "3405803785",
        )) {
            assertNull(HomeServerPairing(away, "abc"), away)
        }
        for (home in listOf("ws://desktop:8765", "ws://pc2:8765", "ws://10.0.0.5:8765", "ws://192.168.0.10:8765")) {
            assertNotNull(HomeServerPairing(home, "abc"), home)
        }
    }

    @Test
    fun `unencrypted audio goes to this phone, the home network or the tailnet at the edges of each range, and nowhere just past them`() {
        for (home in listOf(
            "ws://localhost:8765",
            "ws://127.0.0.1:8765",
            "ws://169.254.10.20:8765",
            "ws://172.16.0.1:8765",
            "ws://172.31.255.255:8765",
            "ws://100.64.0.0:8765",
            "ws://router.lan:8765",
            "ws://pc.home.arpa:8765",
            "ws://DESKTOP.LOCAL:8765",
            "ws://[::1]:8765",
            "ws://[fd7a:115c:a1e0::1]:8765",
            "ws://[fe80::1]:8765",
        )) {
            assertNotNull(HomeServerPairing(home, "abc"), home)
        }
        for (away in listOf(
            "ws://100.63.255.255:8765",
            "ws://172.15.255.255:8765",
            "ws://192.169.0.1:8765",
            "ws://169.253.1.1:8765",
            "ws://11.0.0.1:8765",
            "ws://128.0.0.1:8765",
            "ws://10.0.0.256:8765",
            "ws://[2001:db8::1]:8765",
            "ws://[::ffff:8.8.8.8]:8765",
            "ws://local.example.com:8765",
            "ws://desktop.local.example.com:8765",
        )) {
            assertNull(HomeServerPairing(away, "abc"), away)
        }
    }

    @Test
    fun `a pairing link that lost its slashes on the way is still recognised as one, so the phone can say it's damaged`() {
        assertTrue(HomeServerPairing.isPairingLink(URI("ozen://pair?address=wss://x.net&code=abc")))
        assertTrue(HomeServerPairing.isPairingLink(URI("ozen:pair?address=wss://x.net&code=abc")))
        assertFalse(HomeServerPairing.isPairingLink(URI("ozen://settings")))
        assertFalse(HomeServerPairing.isPairingLink(URI("ozen:settings")))
        assertFalse(HomeServerPairing.isPairingLink(URI("https://example.com/pair")))
    }

    @Test
    fun `a pairing link that lost its slashes on the way still pairs, checked like any other`() {
        val pin = "EqUZTsqNgJ8Ol0fkhpLbMwToY-7X9n7_oEzJ2hZACBk"
        val whole = HomeServerPairing.from(URI("ozen://pair?address=wss://192.168.1.20:8766&code=example-code-123&pin=$pin"))
        assertNotNull(whole)
        for (link in listOf(
            "ozen:pair?address=wss://192.168.1.20:8766&code=example-code-123&pin=$pin",
            "OZEN:Pair/?address=wss%3A%2F%2F192.168.1.20%3A8766&code=example-code-123&pin=$pin",
        )) {
            assertEquals(whole, HomeServerPairing.from(URI(link)), link)
        }
        assertEquals("wss://desktop.tail.ts.net", HomeServerPairing.from(URI("ozen:pair?address=wss://desktop.tail.ts.net&code=example-code-123"))?.address)
        assertTrue(HomeServerPairing.isRefusedLink(URI("ozen:pair?address=192.168.1.20&code=example-code-123")))
        for (link in listOf(
            "ozen:pair?address=wss://192.168.1.20:8766&code=",
            "ozen:pair?address=ws://8.8.8.8:8765&code=example-code-123",
            "ozen:pair",
            "ozen:pairing?address=wss://192.168.1.20:8766&code=example-code-123",
            "ozen:settings?address=wss://192.168.1.20:8766&code=example-code-123",
            "ozen:/pair?address=wss://192.168.1.20:8766&code=example-code-123",
        )) {
            assertNull(HomeServerPairing.from(URI(link)), link)
        }
    }

    @Test
    fun `a link cut off after its pin's name doesn't pair without the pin it asked for`() {
        for (link in listOf(
            "ozen://pair?address=wss://192.168.1.20:8766&code=example-code-123&pin",
            "ozen:pair?address=wss://192.168.1.20:8766&code=example-code-123&pin",
            "ozen://pair?address=wss://192.168.1.20:8766&pin&code=example-code-123",
        )) {
            assertNull(HomeServerPairing.from(URI(link)), link)
            assertTrue(HomeServerPairing.isPairingLink(URI(link)), link)
        }
        assertNull(assertNotNull(HomeServerPairing.from(URI("ozen://pair?address=wss://desktop.tail.ts.net&code=example-code-123"))).pin)
    }

    @Test
    fun `the address field keeps what was typed when its row comes back, and otherwise shows the saved address`() {
        assertEquals("10.0.0.5", HomeServer.addressField("", "", "10.0.0.5"))
        assertEquals("192.168.1.", HomeServer.addressField("192.168.1.", "10.0.0.5", "10.0.0.5"))
        assertEquals("wss://pc.example.ts.net", HomeServer.addressField("10.0.0.5", "10.0.0.5", "wss://pc.example.ts.net"))
    }

    @Test
    fun `an address typed but never saved is kept as Settings closes, unless it is unchanged, empty or not an address`() {
        assertEquals("wss://pc.example.ts.net", HomeServer.unsavedAddress(" wss://pc.example.ts.net\n", "10.0.0.5"))
        assertEquals("192.168.1.20", HomeServer.unsavedAddress("192.168.1.20", ""))
        assertNull(HomeServer.unsavedAddress("10.0.0.5 ", "10.0.0.5"))
        assertNull(HomeServer.unsavedAddress("", "10.0.0.5"))
        assertNull(HomeServer.unsavedAddress("my computer", "10.0.0.5"))
    }

    @Test
    fun `audio goes out as little-endian 16-bit samples, clipped, with a broken sample sent as silence`() {
        val bytes = HomeServer.pcm16(floatArrayOf(0f, 1f, -1f, 2f, Float.NaN))
        assertContentEquals(byteArrayOf(0, 0, 0xFF.toByte(), 0x7F, 0x01, 0x80.toByte(), 0xFF.toByte(), 0x7F, 0, 0), bytes)
        assertContentEquals(byteArrayOf(0x01, 0x80.toByte()), HomeServer.pcm16(floatArrayOf(-2f)))
    }

    @Test
    fun `a text frame's sureness, which marks an unsure line, and its per-segment numbers are read, a frame without them still parses`() {
        val frame = """{"type":"text","utterance":2,"text":"כן","final":true,"confidence":0.8,"segments":[{"text":"כן","no_speech":0.1,"logprob":-0.3,"compression":1.2}]}"""
        val message = assertNotNull(HomeServerMessage.parse(frame) as? HomeServerMessage.Text, "not a text frame")
        assertEquals(0.8f, message.confidence)
        assertEquals(listOf(WhisperSegmentSummary(text = "כן", noSpeechProb = 0.1f, avgLogprob = -0.3f, compressionRatio = 1.2f)), message.segments)
        val bare = assertNotNull(
            HomeServerMessage.parse("""{"type":"text","utterance":0,"text":"כן","final":true}""") as? HomeServerMessage.Text,
            "not a text frame",
        )
        assertNull(bare.confidence)
        assertNull(bare.segments)
    }

    @Test
    fun `the first frame says hello as the server reads it - version, token, language, the names list, why the phone came and which phone, the beam only when picked`() {
        fun fields(text: String): JsonObject = Json.parseToJsonElement(text).jsonObject
        val hello = fields(HomeServer.hello("t", "he", listOf("Ruti", "אבי"), purpose = "report", client = "Ozen 1 (1), iOS 26", beam = 5))
        assertEquals(
            buildJsonObject {
                put("type", "hello")
                put("version", HomeServer.PROTOCOL_VERSION)
                put("token", "t")
                put("language", "he")
                put("vocabulary", JsonArray(listOf(JsonPrimitive("Ruti"), JsonPrimitive("אבי"))))
                put("purpose", "report")
                put("client", "Ozen 1 (1), iOS 26")
                put("beam", 5)
            },
            hello,
        )
        val plain = fields(HomeServer.hello("t", "en", emptyList()))
        assertEquals("captions", plain["purpose"]?.jsonPrimitive?.content)
        assertNull(plain["beam"])
        assertEquals(1, HomeServer.PROTOCOL_VERSION)
    }

    @Test
    fun `ready and error messages missing their optional fields fall back to empty strings instead of failing to parse`() {
        assertEquals(HomeServerMessage.Ready(""), HomeServerMessage.parse("""{"type":"ready"}"""))
        assertEquals(HomeServerMessage.Refused("", ""), HomeServerMessage.parse("""{"type":"error"}"""))
    }

    @Test
    fun `a segment missing no_speech, logprob or compression falls back to defaults instead of being dropped`() {
        val frame = """{"type":"text","utterance":0,"text":"כן","final":true,"segments":[{"text":"כן"}]}"""
        val message = assertNotNull(HomeServerMessage.parse(frame) as? HomeServerMessage.Text, "not a text frame")
        assertEquals(listOf(WhisperSegmentSummary(text = "כן", noSpeechProb = 0f, avgLogprob = 0f, compressionRatio = 1f)), message.segments)
    }

    @Test
    fun `the saved pin counts for the announcement only while the typed address is the saved one`() {
        assertEquals("abc", HomeServer.announcementPin("wss://home.example", "wss://home.example", "abc"))
        assertEquals("abc", HomeServer.announcementPin(" wss://home.example ", "wss://home.example", "abc"))
        assertEquals(null, HomeServer.announcementPin("ws://192.168.1.20:8765", "wss://home.example", "abc"))
        assertEquals(null, HomeServer.announcementPin("wss://home.example", "wss://home.example", null))
    }

    @Test
    fun `a failed write is said as a failure, never as saved`() {
        Localization.withLanguage(UILanguage.English) {
            assertEquals("Saving on the phone failed", HomeServer.addressSaveOutcome("wss://home.example", null, writeFailed = true))
            assertEquals("Saving on the phone failed", HomeServer.addressSaveOutcome("", null, writeFailed = true))
            assertEquals("Computer address saved", HomeServer.addressSaveOutcome("wss://home.example", null, writeFailed = false))
            assertEquals(
                HomeServer.addressSavedAnnouncement("ws://203.0.113.9:8765", null),
                HomeServer.addressSaveOutcome("ws://203.0.113.9:8765", null, writeFailed = false),
            )
        }
    }

    @Test
    fun `saving an address that shows a caution says the caution after the saved words`() {
        Localization.withLanguage(UILanguage.English) {
            assertEquals("Computer address saved", HomeServer.addressSavedAnnouncement("wss://home.example", null))
            assertEquals("Computer address saved", HomeServer.addressSavedAnnouncement("wss://192.168.1.20:8766", null))
            assertEquals("Computer address removed", HomeServer.addressSavedAnnouncement("", null))
            assertEquals(
                "Computer address saved. Outside the home network, use the address that starts with wss://",
                HomeServer.addressSavedAnnouncement("ws://203.0.113.9:8765", null),
            )
            assertEquals(
                "Computer address saved. The link to the computer isn’t encrypted on the home Wi‑Fi. To encrypt it, scan the code from the computer again.",
                HomeServer.addressSavedAnnouncement("ws://192.168.1.20:8765", null),
            )
            assertEquals("Computer address saved", HomeServer.addressSavedAnnouncement("ws://192.168.1.20:8765", "abc"))
            assertEquals("Computer address saved. That address doesn’t look right", HomeServer.addressSavedAnnouncement(" not an address ", null))
        }
    }

    @Test
    fun `saving the address or the pairing code has words to announce`() {
        Localization.withLanguage(UILanguage.English) {
            assertEquals("Computer address saved", HomeServer.addressSavedText("wss://home.example"))
            assertEquals("Computer address removed", HomeServer.addressSavedText("  "))
            assertEquals("Computer address removed", HomeServer.addressSavedText(""))
            assertEquals("Pairing code saved on the phone", HomeServer.codeSavedText())
        }
    }

    @Test
    fun `a certificate that did not match is its own answer, with words that tell her to scan the QR code again`() {
        val mismatch = EngineAvailability.unavailable(EngineUnavailability.Kind.HomeServerRejected, HomeServer.PAIRING_CHANGED)
        assertEquals(HomeServerCheck.PairingChanged, HomeServerCheck.of(mismatch, 0.1))
        Localization.withLanguage(UILanguage.English) {
            assertEquals("The computer’s pairing changed. Scan its QR code again.", HomeServer.pairingChangedText())
        }
    }

    @Test
    fun `the caption screen words a changed pairing, a missing code and a refused code apart`() {
        Localization.withLanguage(UILanguage.English) {
            assertEquals(HomeServer.pairingChangedText(), HomeServer.rejectionTitle(HomeServer.PAIRING_CHANGED))
            assertEquals("The address or code is missing", HomeServer.rejectionTitle(HomeServer.NO_CODE))
            assertEquals("The home computer didn’t accept the pairing code", HomeServer.rejectionTitle("pairing code refused bad"))
            assertEquals("The home computer didn’t accept the pairing code", HomeServer.rejectionTitle(null))
            val changed = HomeServer.rejectedCoverDetail(HomeServer.PAIRING_CHANGED)
            assertEquals(HomeServer.pairingChangedText() + " · Tap to pause", changed)
            assertFalse(changed.contains("didn’t accept"))
            assertEquals("The address or code is missing · Tap to pause", HomeServer.rejectedCoverDetail(HomeServer.NO_CODE))
            assertTrue(HomeServer.rejectedCoverDetail("pairing code refused bad").contains("didn’t accept the pairing code"))
        }
    }

    @Test
    fun `the check reads an availability as connected with the time it took, a refused code, no answer, or nothing set up yet`() {
        assertEquals(HomeServerCheck.Connected(42), HomeServerCheck.of(EngineAvailability.Available, 0.0424))
        val refused = EngineAvailability.unavailable(EngineUnavailability.Kind.HomeServerRejected, "unauthorized")
        assertEquals(HomeServerCheck.CodeRefused, HomeServerCheck.of(refused, 0.1))
        val silent = EngineAvailability.unavailable(EngineUnavailability.Kind.HomeServerUnreachable, "no answer")
        assertEquals(HomeServerCheck.Unreachable, HomeServerCheck.of(silent, 0.3))
        val noCode = EngineAvailability.unavailable(EngineUnavailability.Kind.HomeServerRejected, HomeServer.NO_CODE)
        assertEquals(HomeServerCheck.NotSetUp, HomeServerCheck.of(noCode, 0.0))
        val noAddress = EngineAvailability.unavailable(EngineUnavailability.Kind.HomeServerUnreachable, HomeServer.NO_ADDRESS)
        assertEquals(HomeServerCheck.NotSetUp, HomeServerCheck.of(noAddress, 0.0))
    }

    @Test
    fun `a host name with letters outside ASCII is given as its punycode form, so the URL has a host to connect to`() {
        assertEquals("xn--5dbqzzl", HomeServer.url("ws://עברית")?.host)
        assertEquals("xn--4ca0b.local", HomeServer.url("ws://ÄÖ.local")?.host)
        assertEquals("xn--4ca0b.local", HomeServer.url("ÄÖ.local")?.host)
        assertEquals(8765, HomeServer.url("ÄÖ.local")?.port)
    }

    @Test
    fun `a computer that cannot caption the language says so, naming the language, and not that it did not answer`() {
        val why = EngineUnavailability(EngineUnavailability.Kind.HomeServerUnreachable, HomeServer.UNSUPPORTED_LANGUAGE)
        assertTrue(HomeServer.languageNotCovered(why))
        assertFalse(HomeServer.languageNotCovered(EngineUnavailability(EngineUnavailability.Kind.HomeServerUnreachable, "no answer")) || HomeServer.languageNotCovered(null))
        assertFalse(HomeServer.answeredWrongly(why))
        Localization.withLanguage(UILanguage.English) {
            val name = UILanguage.Spanish.spokenName
            assertEquals("The home computer can’t caption $name", HomeServer.languageNotCoveredTitle(UILanguage.Spanish))
            assertEquals("The home computer can’t caption $name, so the phone carries on by itself · Tap to pause", HomeServer.languageCoverDetail(why.detail, UILanguage.Spanish))
            assertNull(HomeServer.languageCoverDetail("no answer", UILanguage.Spanish))
            assertNull(HomeServer.addressCoverDetail(why.detail))
            assertEquals("The home computer can’t caption this language. Open Ozen to continue.", HomeServer.languageNotCoveredNoticeText())
        }
    }

    @Test
    fun `a computer that answered wrongly has one plain message, never check that it is on`() {
        val wrong = EngineUnavailability(EngineUnavailability.Kind.HomeServerUnreachable, HomeServer.ANSWERED_WRONGLY_PREFIX + "server said bad_request hello expected")
        val down = EngineUnavailability(EngineUnavailability.Kind.HomeServerUnreachable, "no answer")
        assertTrue(HomeServer.answeredWrongly(wrong))
        assertFalse(HomeServer.answeredWrongly(down) || HomeServer.answeredWrongly(null))
        assertFalse(HomeServer.answeredWrongly(EngineUnavailability(EngineUnavailability.Kind.HomeServerRejected, wrong.detail)))
        Localization.withLanguage(UILanguage.English) {
            val text = "The computer answered, but not as Ozen expected. Restart Ozen on the computer, or scan its QR code again."
            assertEquals(text, HomeServer.answeredWronglyText())
            assertEquals("$text · Tap to pause", HomeServer.addressCoverDetail(wrong.detail))
            assertNull(HomeServer.addressCoverDetail("no answer"))
        }
    }

    @Test
    fun `no saved address and a refused plain address each have their own words, never check that it is on`() {
        val none = EngineUnavailability(EngineUnavailability.Kind.HomeServerUnreachable, HomeServer.NO_ADDRESS)
        val plain = EngineUnavailability(EngineUnavailability.Kind.HomeServerUnreachable, HomeServer.NEEDS_ENCRYPTION)
        val down = EngineUnavailability(EngineUnavailability.Kind.HomeServerUnreachable, "no answer")
        assertTrue(HomeServer.missingAddress(none))
        assertFalse(HomeServer.missingAddress(plain) || HomeServer.missingAddress(down) || HomeServer.missingAddress(null))
        Localization.withLanguage(UILanguage.English) {
            assertEquals("The address or code is missing", HomeServer.rejectionTitle(HomeServer.NO_ADDRESS))
            assertEquals("The address or code is missing · Tap to pause", HomeServer.addressCoverDetail(HomeServer.NO_ADDRESS))
            assertEquals("Outside the home network, use the address that starts with wss:// · Tap to pause", HomeServer.addressCoverDetail(HomeServer.NEEDS_ENCRYPTION))
            assertNull(HomeServer.addressCoverDetail("no answer"))
            assertNull(HomeServer.addressCoverDetail(null))
        }
    }
}
