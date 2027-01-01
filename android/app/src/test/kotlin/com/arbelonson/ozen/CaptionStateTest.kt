package com.arbelonson.ozen

import com.arbelonson.ozen.core.AudioInputDescriptor
import com.arbelonson.ozen.core.AudioPortType
import com.arbelonson.ozen.core.CaptionLayout
import com.arbelonson.ozen.core.EnginePreparationProgress
import com.arbelonson.ozen.core.EngineUnavailability
import com.arbelonson.ozen.core.KeywordHit
import com.arbelonson.ozen.core.KeywordMatch
import com.arbelonson.ozen.core.LockScreenTextSize
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.PipelineFailure
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.RoutedElsewhere
import com.arbelonson.ozen.core.SoundEventCatalog
import com.arbelonson.ozen.core.SoundAlert
import com.arbelonson.ozen.core.TranscriptSegment
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.arbelonson.ozen.core.UILanguage
import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotEquals
import kotlin.test.assertNotSame
import kotlin.test.assertNull
import kotlin.test.assertSame
import kotlin.test.assertTrue

class CaptionStateTest {
    @Test
    fun statusFollowsTheActiveRecognizerEvenWhenTheCloudIsSelected() = Localization.withLanguage(UILanguage.English) {
        val live = CaptionScreenState(
            phase = PipelinePhase.Listening,
            engine = TranscriptionEngineKind.Cloud,
            activeProvider = com.arbelonson.ozen.core.CloudProvider.Groq,
        )
        assertEquals("Voice goes to Groq", live.voiceDestination)
        val local = live.copy(engine = TranscriptionEngineKind.WhisperKit, coveringForCloud = true, coveredEngine = live.engine)
        assertEquals("Voice stays on this phone", local.voiceDestination)
        assertNull(live.copy(soundsOnly = true).voiceDestination)
        assertNull(live.copy(interruptedBySystem = true).voiceDestination)
        assertNull(live.copy(phase = PipelinePhase.Paused).voiceDestination)
    }

    @Test
    fun `a problem only whoever set up the phone can fix offers to write to them, stopped or covered for, and nothing else does`() {
        Localization.withLanguage(UILanguage.English) {
            fun failed(kind: EngineUnavailability.Kind) = CaptionScreenState(
                phase = PipelinePhase.Failed(PipelineFailure(PipelineFailure.Kind.EngineUnavailable, "", engineUnavailability = EngineUnavailability(kind, ""))),
            )
            fun covering(kind: EngineUnavailability.Kind) = CaptionScreenState(phase = PipelinePhase.Listening, coveringForCloud = true, coverReason = kind)
            val phone = "050-123-4567"
            for (state in listOf(failed(EngineUnavailability.Kind.CloudOutOfCredit), covering(EngineUnavailability.Kind.CloudOutOfCredit))) {
                assertTrue(state.helperMessage(phone).orEmpty().startsWith("sms:0501234567?body=Can%20you%20help"), "$state")
                assertNull(state.helperMessage(""))
            }
            assertNull(failed(EngineUnavailability.Kind.NoInternet).helperMessage(phone))
            assertNull(covering(EngineUnavailability.Kind.NoInternet).helperMessage(phone))
            assertNull(CaptionScreenState(phase = PipelinePhase.Listening).helperMessage(phone))
        }
    }

    @Test
    fun `the lighter-model card shows only when captions are stopped and no call holds the audio`() {
        assertTrue(CaptionScreenState(phase = PipelinePhase.Idle).allowsModelOffer)
        assertTrue(CaptionScreenState(phase = PipelinePhase.Paused).allowsModelOffer)
        assertFalse(CaptionScreenState(phase = PipelinePhase.Listening).allowsModelOffer)
        assertFalse(CaptionScreenState(phase = PipelinePhase.Listening, interruptedBySystem = true).allowsModelOffer)
        assertFalse(CaptionScreenState(phase = PipelinePhase.Paused, interruptedBySystem = true).allowsModelOffer)
    }

    private fun line(text: String, committed: Boolean) =
        TranscriptSegment(id = UUID.randomUUID(), text = text, isCommitted = committed, startTimestamp = 0.0, lastUpdateTimestamp = 0.0)

    private fun show(phase: PipelinePhase, segments: List<TranscriptSegment> = emptyList(), interrupted: Boolean = false) =
        CaptionState.show(phase, engine = null, interruptedBySystem = interrupted, scheduledRetry = null, segments = segments)

    @Test
    fun `the status says what the captions are doing beyond their phase, as the iPhone's does`() = Localization.withLanguage(UILanguage.English) {
        CaptionState.clear()
        val status = { CaptionState.screen.value.status }
        CaptionState.show(
            PipelinePhase.Listening, engine = TranscriptionEngineKind.WhisperKit, interruptedBySystem = false, scheduledRetry = null, segments = emptyList(),
            coveringForCloud = true, coveredEngine = TranscriptionEngineKind.HomeServer, coverReason = EngineUnavailability.Kind.HomeServerUnreachable,
        )
        assertEquals("Can’t reach the home computer, so the phone carries on by itself · Tap to pause", status().detail)

        CaptionState.show(PipelinePhase.Paused, engine = null, interruptedBySystem = false, scheduledRetry = null, segments = emptyList(), pausedForSpeech = true)
        assertEquals("The phone is talking", status().title)
        assertEquals(PhasePresentation.Action.StopSpeaking, status().action)
        CaptionState.show(PipelinePhase.Paused, engine = null, interruptedBySystem = false, scheduledRetry = null, segments = emptyList())
        assertEquals(PhasePresentation.Action.Resume, status().action)

        val downloading = PipelinePhase.PreparingEngine(EnginePreparationProgress(EnginePreparationProgress.Stage.DownloadingModel, fraction = 0.5))
        CaptionState.show(downloading, engine = TranscriptionEngineKind.WhisperKit, interruptedBySystem = false, scheduledRetry = null, segments = emptyList(), downloadSecondsRemaining = 300.0)
        assertTrue(status().detail?.startsWith("About 5 minutes left") == true, "${status().detail}")

        val unreachable = PipelinePhase.Failed(
            PipelineFailure(PipelineFailure.Kind.EngineUnavailable, "", EngineUnavailability(EngineUnavailability.Kind.HomeServerUnreachable, "")),
        )
        CaptionState.show(unreachable, engine = TranscriptionEngineKind.HomeServer, interruptedBySystem = false, scheduledRetry = null, segments = emptyList(), offerBackup = true)
        assertEquals(PhasePresentation.Action.OpenBackupSettings, status().action)
        CaptionState.show(unreachable, engine = TranscriptionEngineKind.HomeServer, interruptedBySystem = false, scheduledRetry = null, segments = emptyList())
        assertFalse(status().action == PhasePresentation.Action.OpenBackupSettings)
        CaptionState.clear()
    }

    @Test
    fun `the pipeline's lines show in order, the committed ones as final`() {
        val done = line("שלום לכולם", committed = true)
        val growing = line("מה שלומך", committed = false)
        show(PipelinePhase.Listening, listOf(done, growing))
        assertEquals(
            listOf(
                CaptionLine(done.id, CaptionLayout.displayText("שלום לכולם", "he"), isFinal = true, copied = CaptionLayout.copiedText("שלום לכולם"), spoken = "שלום לכולם"),
                CaptionLine(growing.id, CaptionLayout.displayText("מה שלומך", "he"), isFinal = false, copied = CaptionLayout.copiedText("מה שלומך"), spoken = "מה שלומך"),
            ),
            CaptionState.screen.value.lines,
        )
    }

    @Test
    fun `a name heads each run of lines by one person, every line keeps it for the screen reader, and a line without a voice has none`() {
        fun said(text: String, voice: Int?, at: Double) =
            TranscriptSegment(id = UUID.randomUUID(), text = text, isCommitted = true, speakerClusterID = voice, startTimestamp = at, lastUpdateTimestamp = at)
        val lines = listOf(
            said("Good morning", 0, 0.0),
            said("How did you sleep", 2, 1.0),
            said("Fine", 1, 2.0),
            said("And you", null, 3.0),
            said("Me too", 0, 4.0),
            said("Later on", 0, 4.0 + CaptionLayout.QUIET_GAP_SECONDS),
        )
        val names = mapOf(0 to "Dana", 1 to "Speaker 2", 2 to "Dana")
        CaptionState.show(
            PipelinePhase.Listening, engine = null, interruptedBySystem = false, scheduledRetry = null, segments = lines,
            speakerName = { names.getValue(it.speakerClusterID!!) },
        )
        val shown = CaptionState.screen.value.lines
        assertEquals(listOf("Dana", "Dana", "Speaker 2", null, "Dana", "Dana"), shown.map { it.speaker })
        assertEquals(listOf(true, false, true, false, true, true), shown.map { it.showsSpeaker })
        assertEquals(listOf(0, 2, 1, null, 0, 0), shown.map { it.speakerCluster })
        show(PipelinePhase.Listening, lines)
        assertTrue(CaptionState.screen.value.lines.all { it.speaker == null && !it.showsSpeaker })
    }

    @Test
    fun `two people whose names share a colour by hash each get their own on the caption screen, as on the iPhone`() {
        fun said(text: String, voice: Int, at: Double) =
            TranscriptSegment(id = UUID.randomUUID(), text = text, isCommitted = true, speakerClusterID = voice, startTimestamp = at, lastUpdateTimestamp = at)
        val names = mapOf(0 to "Mom", 1 to "Dad")
        CaptionState.show(
            PipelinePhase.Listening, engine = null, interruptedBySystem = false, scheduledRetry = null,
            segments = listOf(said("Good morning", 0, 0.0), said("Morning", 1, 1.0), said("Tea?", 0, 2.0)),
            speakerName = { names.getValue(it.speakerClusterID!!) },
        )
        val shown = CaptionState.screen.value.lines
        assertNotEquals(shown[0].speakerSlot, shown[1].speakerSlot)
        assertEquals(shown[0].speakerSlot, shown[2].speakerSlot)
        for (light in listOf(false, true)) {
            assertNotEquals(SpeakerColour.of(0, "Mom", light, shown[0].speakerSlot), SpeakerColour.of(1, "Dad", light, shown[1].speakerSlot))
        }
    }

    @Test
    fun `a line of only numbers reads the way the spoken language does, not always from the right`() {
        val time = line("10:30", committed = true)
        CaptionState.show(PipelinePhase.Listening, engine = null, interruptedBySystem = false, scheduledRetry = null, segments = listOf(time), languageCode = "en")
        assertEquals("10:30", CaptionState.screen.value.lines.single().text)
        CaptionState.show(PipelinePhase.Listening, engine = null, interruptedBySystem = false, scheduledRetry = null, segments = listOf(time), languageCode = "he")
        assertEquals(CaptionLayout.displayText("10:30", "he"), CaptionState.screen.value.lines.single().text)
        assertTrue(CaptionState.screen.value.lines.single().text != "10:30")
        assertEquals("10:30", CaptionState.screen.value.lines.single().spoken)
    }

    @Test
    fun `a line with any Hebrew in it is laid out from the right, as on the iPhone, whatever its first word`() {
        fun rightToLeft(text: String, languageCode: String): Boolean {
            CaptionState.show(PipelinePhase.Listening, engine = null, interruptedBySystem = false, scheduledRetry = null, segments = listOf(line(text, committed = true)), languageCode = languageCode)
            return CaptionState.screen.value.lines.single().rightToLeft
        }
        assertTrue(rightToLeft("OK, אז נתראה", "en"))
        assertTrue(rightToLeft("WhatsApp. שלום, מה שלומך", "he"))
        assertTrue(rightToLeft("שלום", "he"))
        assertFalse(rightToLeft("See you at dinner", "en"))
        assertFalse(rightToLeft("See you at dinner", "he"))
        assertTrue(rightToLeft("10:30", "he"))
        assertFalse(rightToLeft("10:30", "en"))
    }

    @Test
    fun `a starred line shows starred, a star given shows at once, and a line copies as said`() {
        val pills = line("Take two pills after dinner", committed = true)
        val phone = line("תתקשרי למרפאה 050 123 4567", committed = true)
        CaptionState.show(PipelinePhase.Listening, engine = null, interruptedBySystem = false, scheduledRetry = null, segments = listOf(pills, phone), starred = { it == pills.id })
        assertEquals(listOf(true, false), CaptionState.screen.value.lines.map { it.starred })
        assertEquals(CaptionLayout.copiedText("תתקשרי למרפאה 050 123 4567"), CaptionState.screen.value.lines[1].copied)

        CaptionState.markStarred(phone.id, true)
        CaptionState.markStarred(pills.id, false)
        assertEquals(listOf(false, true), CaptionState.screen.value.lines.map { it.starred })
    }

    @Test
    fun `a provisional line stays final for editing and settles even when its words do not change`() {
        val segment = line("Meet me by the entrance", committed = true)
        show(PipelinePhase.Listening, listOf(segment.copy(isProvisionalCommit = true)))
        val provisional = CaptionState.screen.value.lines.single()
        assertTrue(provisional.isFinal)
        assertFalse(provisional.isSettled)

        show(PipelinePhase.Listening, listOf(segment))
        val settled = CaptionState.screen.value.lines.single()
        assertTrue(settled.isSettled)
        assertEquals(provisional.copy(isProvisionalCommit = false), settled)
    }

    @Test
    fun `a phone number becomes callable only once the engine has settled its line`() {
        val settled = line("Call the clinic on 050 123 4567", committed = true)
        val provisional = TranscriptSegment(
            id = UUID.randomUUID(), text = "Or the office on 03 123 4567", isCommitted = true, startTimestamp = 0.0, lastUpdateTimestamp = 0.0, isProvisionalCommit = true,
        )
        val growing = line("And the pharmacy on 052 765 4321", committed = false)
        show(PipelinePhase.Listening, listOf(settled, provisional, growing))
        assertEquals(listOf(listOf("0501234567"), emptyList(), emptyList()), CaptionState.screen.value.lines.map { line -> line.phones.map { it.dialable } })
    }

    @Test
    fun `a line with an important word is marked, and a word heard stays through new captions until cleared`() {
        val name = line("Grandma, dinner is ready", committed = true)
        val other = line("Pass the salt", committed = true)
        CaptionState.show(PipelinePhase.Listening, engine = null, interruptedBySystem = false, scheduledRetry = null, segments = listOf(name, other), keywordHits = setOf(name.id))
        assertEquals(listOf(true, false), CaptionState.screen.value.lines.map { it.important })
        val word = HeardWord(UUID.randomUUID(), "Grandma", 1_800_000_000.0)
        CaptionState.heard(word)
        show(PipelinePhase.Listening, listOf(name, other))
        assertEquals(word, CaptionState.screen.value.heard)
        CaptionState.clear()
        assertNull(CaptionState.screen.value.heard)
    }

    @Test
    fun `the phone speaking stays known through new captions until it stops`() {
        CaptionState.speaking(true)
        show(PipelinePhase.Paused, listOf(line("Hello", committed = true)))
        assertTrue(CaptionState.screen.value.speaking)
        CaptionState.speaking(false)
        assertFalse(CaptionState.screen.value.speaking)
    }

    @Test
    fun `a failed save stays on the screen through new captions until it is cleared`() {
        CaptionState.savingTrouble(true)
        show(PipelinePhase.Listening, listOf(line("Hello", committed = true)))
        assertTrue(CaptionState.screen.value.savingTrouble)
        CaptionState.savingTrouble(false)
        assertFalse(CaptionState.screen.value.savingTrouble)
    }

    @Test
    fun `the microphones and the one in use stay through new captions`() {
        val phone = AudioInputDescriptor("builtInMic:", "Phone microphone", AudioPortType.BuiltInMic)
        val lapel = AudioInputDescriptor("usb:1", "Lapel mic", AudioPortType.Usb)
        CaptionState.inputs(listOf(phone, lapel), selected = "usb:1")
        show(PipelinePhase.Listening, listOf(line("Hello", committed = true)))
        assertEquals(listOf(phone, lapel), CaptionState.screen.value.inputs)
        assertEquals(lapel, CaptionState.screen.value.selectedInput)
        CaptionState.inputs(listOf(phone), selected = "usb:1")
        assertNull(CaptionState.screen.value.selectedInput)
        CaptionState.clear()
    }

    @Test
    fun `a microphone that dropped stays said through new captions until the pipeline lets it go`() {
        val phone = AudioInputDescriptor("builtInMic:", "Phone microphone", AudioPortType.BuiltInMic)
        val lapel = AudioInputDescriptor("usb:1", "Lapel mic", AudioPortType.Usb)
        CaptionState.inputs(listOf(phone), selected = "builtInMic:", dropped = lapel)
        show(PipelinePhase.Listening, listOf(line("Hello", committed = true)))
        assertEquals(lapel, CaptionState.screen.value.dropped)
        CaptionState.inputs(listOf(phone), selected = "builtInMic:")
        assertNull(CaptionState.screen.value.dropped)
        CaptionState.clear()
    }

    @Test
    fun `the microphone really recording and a routing notice stay through new captions until the pipeline lets them go`() {
        val phone = AudioInputDescriptor("builtInMic:", "Phone microphone", AudioPortType.BuiltInMic)
        val lapel = AudioInputDescriptor("bluetooth:aa", "Lapel Pro", AudioPortType.Bluetooth)
        val routed = RoutedElsewhere(lapel, phone)
        CaptionState.inputs(listOf(phone, lapel), selected = "bluetooth:aa", inUse = phone, routedElsewhere = routed)
        show(PipelinePhase.Listening, listOf(line("Hello", committed = true)))
        assertEquals(phone, CaptionState.screen.value.inputInUse)
        assertEquals(routed, CaptionState.screen.value.routedElsewhere)
        CaptionState.inputs(listOf(phone, lapel), selected = "bluetooth:aa")
        assertNull(CaptionState.screen.value.inputInUse)
        assertNull(CaptionState.screen.value.routedElsewhere)
        CaptionState.clear()
    }

    @Test
    fun `captions count as running only while listening and not held for a call, as on the iPhone`() {
        assertTrue(CaptionScreenState(phase = PipelinePhase.Listening).captionsRunning)
        assertFalse(CaptionScreenState(phase = PipelinePhase.Listening, interruptedBySystem = true).captionsRunning)
        assertFalse(CaptionScreenState(phase = PipelinePhase.Paused).captionsRunning)
        assertFalse(CaptionScreenState(phase = PipelinePhase.Idle).captionsRunning)
    }

    @Test
    fun `the important words heard lately are the last ten, newest first`() {
        val grandma = UUID.randomUUID()
        val hits = (1..12).map { KeywordHit(segmentID = UUID.randomUUID(), match = KeywordMatch(grandma, "סבתא", "סבתא", 0), timestamp = it.toDouble()) }
        CaptionState.show(PipelinePhase.Listening, engine = null, interruptedBySystem = false, scheduledRetry = null, segments = emptyList(), recentlyHeard = hits)
        assertEquals((12 downTo 3).map { it.toDouble() }, CaptionState.screen.value.recentlyHeard.map { it.timestamp })
    }

    @Test
    fun `who said each important word heard lately is kept when their voice is known`() {
        val alert = UUID.randomUUID()
        val known = TranscriptSegment(id = UUID.randomUUID(), text = "Grandma is here", isCommitted = true, speakerClusterID = 1, startTimestamp = 1.0, lastUpdateTimestamp = 1.0)
        val unknown = TranscriptSegment(id = UUID.randomUUID(), text = "Grandma called", isCommitted = true, speakerClusterID = null, startTimestamp = 2.0, lastUpdateTimestamp = 2.0)
        val hit = { line: UUID, at: Double -> KeywordHit(segmentID = line, match = KeywordMatch(alert, "סבתא", "סבתא", 0), timestamp = at) }
        val hits = listOf(hit(known.id, 1.0), hit(unknown.id, 2.0), hit(UUID.randomUUID(), 3.0))
        CaptionState.show(
            PipelinePhase.Listening, engine = null, interruptedBySystem = false, scheduledRetry = null,
            segments = listOf(known, unknown), recentlyHeard = hits, speakerName = { "Dana" },
        )
        assertEquals(mapOf(hits[0].id to "Dana"), CaptionState.screen.value.recentlyHeardBy)
    }

    @Test
    fun `only the newest two hundred lines are kept on the screen`() {
        val segments = (1..205).map { line("line $it", committed = true) }
        show(PipelinePhase.Listening, segments)
        val lines = CaptionState.screen.value.lines
        assertEquals(200, lines.size)
        assertEquals(segments[5].id, lines.first().id)
        assertEquals(segments.last().id, lines.last().id)
    }

    @Test
    fun `past the lines kept, the top of the screen says where the earlier ones went`() {
        val segments = (1..205).map { line("line $it", committed = true) }
        val saved = UUID.randomUUID()
        CaptionState.show(PipelinePhase.Listening, engine = null, interruptedBySystem = false, scheduledRetry = null, segments = segments, conversation = { if (it == 4) saved else null })
        assertEquals(EarlierLines(conversation = saved, line = segments[4].id), CaptionState.screen.value.earlier)
        show(PipelinePhase.Listening, segments)
        assertEquals(EarlierLines(conversation = null, line = segments[4].id), CaptionState.screen.value.earlier)
        show(PipelinePhase.Listening, segments.take(200))
        assertNull(CaptionState.screen.value.earlier)
    }

    @Test
    fun `while she reads back the drawn lines keep their start, and back at the newest line the usual two hundred return, as on the iPhone`() {
        CaptionState.clear()
        val segments = (1..260).map { line("line $it", committed = true) }
        show(PipelinePhase.Listening, segments.take(210))
        assertEquals(segments[10].id, CaptionState.screen.value.lines.first().id)
        CaptionState.readingBack(lineCountWhenLeft = 210)
        show(PipelinePhase.Listening, segments.take(230))
        assertEquals(segments[10].id, CaptionState.screen.value.lines.first().id)
        assertEquals(220, CaptionState.screen.value.lines.size)
        assertEquals(segments[9].id, CaptionState.screen.value.earlier?.line)
        // Leaving again from a later point, as the jump to missed lines does, keeps the earlier start.
        CaptionState.readingBack(lineCountWhenLeft = 230)
        show(PipelinePhase.Listening, segments.take(240))
        assertEquals(segments[10].id, CaptionState.screen.value.lines.first().id)
        CaptionState.readingBack(lineCountWhenLeft = null)
        show(PipelinePhase.Listening, segments.take(241))
        assertEquals(segments[41].id, CaptionState.screen.value.lines.first().id)
        assertEquals(200, CaptionState.screen.value.lines.size)
        CaptionState.clear()
    }

    @Test
    fun `captions cleared from Settings, an empty list, leave nothing held for the next ones`() {
        CaptionState.clear()
        val segments = (1..230).map { line("line $it", committed = true) }
        show(PipelinePhase.Listening, segments.take(210))
        CaptionState.readingBack(lineCountWhenLeft = 210)
        show(PipelinePhase.Listening, emptyList())
        show(PipelinePhase.Listening, segments)
        assertEquals(segments[30].id, CaptionState.screen.value.lines.first().id)
        assertEquals(200, CaptionState.screen.value.lines.size)
        CaptionState.clear()
    }

    @Test
    fun `cleared lines leave nothing held for the next ones`() {
        CaptionState.clear()
        val segments = (1..230).map { line("line $it", committed = true) }
        show(PipelinePhase.Listening, segments.take(210))
        CaptionState.readingBack(lineCountWhenLeft = 210)
        CaptionState.clear()
        show(PipelinePhase.Listening, segments)
        assertEquals(segments[30].id, CaptionState.screen.value.lines.first().id)
        CaptionState.clear()
    }

    @Test
    fun `a sound alert heard stays on screen while the captions keep changing`() {
        val smoke = SoundAlert(event = SoundEventCatalog.event("smoke_detector")!!, confidence = 0.9, timestamp = 100.0)
        show(PipelinePhase.Listening, listOf(line("שלום", committed = false)))
        CaptionState.soundHeard(smoke, smoke)
        show(PipelinePhase.Listening, listOf(line("שלום לכולם", committed = true)))
        assertEquals(smoke, CaptionState.screen.value.sound)
        assertEquals(smoke, CaptionState.screen.value.heardSound)
    }

    @Test
    fun `a new live sound replaces only its own missed banner`() {
        CaptionState.clear()
        fun heard(sound: String) = SoundAlert(event = SoundEventCatalog.event(sound)!!, confidence = 0.9, timestamp = 100.0)
        val baby = MissedSound(heard("baby_crying"), "10:00")
        val doorbell = MissedSound(heard("door_bell"), "10:10")
        CaptionState.missedSounds(listOf(doorbell, baby))
        val knock = heard("knock")
        CaptionState.soundHeard(knock, knock, appIsActive = false)
        assertEquals(listOf(doorbell, baby), CaptionState.screen.value.missedSounds)
        CaptionState.soundHeard(knock, knock, appIsActive = true)
        assertEquals(listOf(doorbell, baby), CaptionState.screen.value.missedSounds)
        val again = heard("door_bell")
        CaptionState.soundHeard(again, again)
        assertEquals(listOf(baby), CaptionState.screen.value.missedSounds)
        val smoke = MissedSound(heard("smoke_detector"), "02:10")
        val siren = MissedSound(heard("siren"), "02:11")
        CaptionState.missedSounds(listOf(smoke, siren))
        val newer = MissedSound(heard("police_siren"), "03:00")
        CaptionState.addMissedSounds(listOf(newer, doorbell, baby), null)
        assertEquals(3, CaptionState.screen.value.missedSounds.size)
        assertTrue(smoke in CaptionState.screen.value.missedSounds)
        assertTrue(newer in CaptionState.screen.value.missedSounds)
        assertFalse(siren in CaptionState.screen.value.missedSounds)
        CaptionState.addMissedSounds(emptyList(), newer.alert)
        assertFalse(newer in CaptionState.screen.value.missedSounds)
        CaptionState.missedSounds(listOf(smoke, siren))
        val police = heard("police_siren")
        CaptionState.soundHeard(police, police)
        assertEquals(listOf(smoke), CaptionState.screen.value.missedSounds)
        CaptionState.clear()
    }

    @Test
    fun `each line on screen opens the saved conversation of its place in the whole transcript`() {
        val segments = (1..205).map { line("line $it", committed = true) }
        val conversations = segments.indices.map { if (it % 3 == 0) null else UUID.randomUUID() }
        CaptionState.show(PipelinePhase.Listening, engine = null, interruptedBySystem = false, scheduledRetry = null, segments = segments, conversation = conversations::get)
        assertEquals(conversations.takeLast(200), CaptionState.screen.value.lines.map { it.conversation })
    }

    @Test
    fun `the status button offers what the pipeline's phase allows`() {
        show(PipelinePhase.Listening)
        assertEquals(PhasePresentation.Action.Pause, CaptionState.screen.value.status.action)
        show(PipelinePhase.Paused)
        assertEquals(PhasePresentation.Action.Resume, CaptionState.screen.value.status.action)
        show(PipelinePhase.Idle)
        assertEquals(PhasePresentation.Action.Start, CaptionState.screen.value.status.action)
    }

    @Test
    fun `a call that silences the microphone says so on the status button`() {
        show(PipelinePhase.Listening, interrupted = true)
        assertEquals("phone.fill", CaptionState.screen.value.status.systemImage)
    }

    @Test
    fun `lines are laid out as on the iPhone, a mixed line read from the right and a long one in paragraphs`() {
        val mixed = line("OK, \u05D0\u05D6 \u05E0\u05EA\u05D7\u05D9\u05DC", committed = true)
        val english = line("Good morning", committed = true)
        val sentence = "\u05E9\u05DC\u05D5\u05DD \u05DC\u05DB\u05D5\u05DC\u05DD \u05D5\u05D1\u05E8\u05D5\u05DB\u05D9\u05DD \u05D4\u05D1\u05D0\u05D9\u05DD."
        val long = line(List(5) { sentence }.joinToString(" "), committed = true)
        show(PipelinePhase.Listening, listOf(mixed, english, long))
        val shown = CaptionState.screen.value.lines.map { it.text }
        assertTrue(shown[0].startsWith("\u200F"), shown[0])
        assertEquals("Good morning", shown[1])
        assertTrue(shown[2].contains("\n"), shown[2])
    }

    private fun showAt(phase: PipelinePhase, lastLineAt: Double, listeningSince: Double) = CaptionState.show(
        phase,
        engine = null,
        interruptedBySystem = false,
        scheduledRetry = null,
        segments = listOf(TranscriptSegment(id = UUID.randomUUID(), text = "a line", isCommitted = true, startTimestamp = lastLineAt, lastUpdateTimestamp = lastLineAt)),
        listeningStartedAt = listeningSince,
    )

    @Test
    fun `the screen stays on while listening, until fifteen minutes pass with nothing said`() {
        showAt(PipelinePhase.Listening, lastLineAt = 1_000.0, listeningSince = 400.0)
        val screen = CaptionState.screen.value
        assertTrue(screen.keepsScreenOn(keepAwakeWhileListening = true, now = 1_000.0 + 14 * 60))
        assertFalse(screen.keepsScreenOn(keepAwakeWhileListening = true, now = 1_000.0 + 15 * 60))
        assertFalse(screen.keepsScreenOn(keepAwakeWhileListening = false, now = 1_000.0))
    }

    @Test
    fun `on the charger the screen stays on through a long quiet, and locks as usual once unplugged`() {
        CaptionState.clear()
        showAt(PipelinePhase.Listening, lastLineAt = 1_000.0, listeningSince = 400.0)
        CaptionState.onCharger(true)
        assertTrue(CaptionState.screen.value.keepsScreenOn(keepAwakeWhileListening = true, now = 1_000.0 + 20 * 60))
        showAt(PipelinePhase.Listening, lastLineAt = 1_000.0, listeningSince = 400.0)
        assertTrue(CaptionState.screen.value.keepsScreenOn(keepAwakeWhileListening = true, now = 1_000.0 + 8 * 3_600))
        assertFalse(CaptionState.screen.value.keepsScreenOn(keepAwakeWhileListening = false, now = 1_000.0))
        CaptionState.onCharger(false)
        assertFalse(CaptionState.screen.value.keepsScreenOn(keepAwakeWhileListening = true, now = 1_000.0 + 20 * 60))
        CaptionState.clear()
    }

    @Test
    fun `around the lines the state stays the same from one word or line to the next and follows what the screen shows`() {
        CaptionState.clear()
        val finished = TranscriptSegment(id = UUID.randomUUID(), text = "We met", isCommitted = true, startTimestamp = 1.0, lastUpdateTimestamp = 1.0)
        val growing = TranscriptSegment(id = UUID.randomUUID(), text = "And then", isCommitted = false, startTimestamp = 1.2, lastUpdateTimestamp = 1.2)
        show(PipelinePhase.Listening, listOf(finished, growing))
        val before = CaptionState.screen.value.aroundTheLines
        show(PipelinePhase.Listening, listOf(finished, growing.copy(text = "And then we", lastUpdateTimestamp = 1.5)))
        assertEquals(before, CaptionState.screen.value.aroundTheLines, "a new word")
        val next = TranscriptSegment(id = UUID.randomUUID(), text = "Left", isCommitted = false, startTimestamp = 1.6, lastUpdateTimestamp = 1.6)
        show(PipelinePhase.Listening, listOf(finished, growing.copy(text = "And then we", isCommitted = true, lastUpdateTimestamp = 1.5), next))
        assertEquals(before, CaptionState.screen.value.aroundTheLines, "a new line")
        show(PipelinePhase.Paused, listOf(finished, growing.copy(text = "And then we", isCommitted = true, lastUpdateTimestamp = 1.5), next))
        assertNotEquals(before, CaptionState.screen.value.aroundTheLines, "the captions paused")
        assertEquals(emptyList(), CaptionState.screen.value.aroundTheLines.lines)
    }

    @Test
    fun `listening that began after the last line counts from when it began`() {
        showAt(PipelinePhase.Listening, lastLineAt = 1_000.0, listeningSince = 5_000.0)
        assertTrue(CaptionState.screen.value.keepsScreenOn(keepAwakeWhileListening = true, now = 5_000.0 + 14 * 60))
    }

    @Test
    fun `paused captions let the screen turn off, and getting ready keeps it on`() {
        showAt(PipelinePhase.Paused, lastLineAt = 1_000.0, listeningSince = 400.0)
        assertFalse(CaptionState.screen.value.keepsScreenOn(keepAwakeWhileListening = true, now = 1_000.0))
        showAt(PipelinePhase.StartingAudio, lastLineAt = 1_000.0, listeningSince = 400.0)
        assertTrue(CaptionState.screen.value.keepsScreenOn(keepAwakeWhileListening = false, now = 1_000.0 + 3_600))
    }

    @Test
    fun `the buttons slide away once captions have run five seconds untouched`() {
        show(PipelinePhase.Listening, listOf(line("Hello", committed = true)))
        val screen = CaptionState.screen.value
        assertFalse(screen.hidesButtons(autoHide = true, followingLatest = true, screenReaderOn = false, lastTouchAt = 100.0, now = 103.0))
        assertTrue(screen.hidesButtons(autoHide = true, followingLatest = true, screenReaderOn = false, lastTouchAt = 100.0, now = 106.0))
    }

    @Test
    fun `the buttons stay when switched off, scrolled up, with a screen reader, paused, empty or cut off by a call`() {
        show(PipelinePhase.Listening, listOf(line("Hello", committed = true)))
        val screen = CaptionState.screen.value
        assertFalse(screen.hidesButtons(autoHide = false, followingLatest = true, screenReaderOn = false, lastTouchAt = 100.0, now = 160.0))
        assertFalse(screen.hidesButtons(autoHide = true, followingLatest = false, screenReaderOn = false, lastTouchAt = 100.0, now = 160.0))
        assertFalse(screen.hidesButtons(autoHide = true, followingLatest = true, screenReaderOn = true, lastTouchAt = 100.0, now = 160.0))
        show(PipelinePhase.Paused, listOf(line("Hello", committed = true)))
        assertFalse(CaptionState.screen.value.hidesButtons(autoHide = true, followingLatest = true, screenReaderOn = false, lastTouchAt = 100.0, now = 160.0))
        show(PipelinePhase.Listening)
        assertFalse(CaptionState.screen.value.hidesButtons(autoHide = true, followingLatest = true, screenReaderOn = false, lastTouchAt = 100.0, now = 160.0))
        show(PipelinePhase.Listening, listOf(line("Hello", committed = true)), interrupted = true)
        assertFalse(CaptionState.screen.value.hidesButtons(autoHide = true, followingLatest = true, screenReaderOn = false, lastTouchAt = 100.0, now = 160.0))
    }

    @Test
    fun `a finished line the engine doubted is marked with the words it doubted, a sure or growing one is not`() {
        val doubted = line("we will meet at the clinic at ten", committed = true).copy(confidence = 0.5f, uncertainWords = listOf("ten"))
        val sure = line("see you there then", committed = true).copy(confidence = 0.95f)
        val growing = line("and bring the letter from", committed = false).copy(confidence = 0.3f, uncertainWords = listOf("letter"))
        show(PipelinePhase.Listening, listOf(doubted, sure, growing))
        val lines = CaptionState.screen.value.lines
        assertEquals(listOf(true, false, false), lines.map { it.unsure })
        assertEquals(listOf(listOf("ten"), emptyList(), emptyList()), lines.map { it.doubtfulWords })
    }

    @Test
    fun `a line without its own scorer is judged by the model transcribing now`() {
        val segment = line("we will meet at the clinic at ten", committed = true).copy(confidence = 0.82f)
        fun unsureWith(model: String): Boolean {
            CaptionState.show(
                PipelinePhase.Listening, engine = null, interruptedBySystem = false, scheduledRetry = null, segments = listOf(segment),
                scoringEngine = TranscriptionEngineKind.WhisperKit, scoringModel = model,
            )
            return CaptionState.screen.value.lines.single().unsure
        }
        assertTrue(unsureWith("ozen-turbo-hebrew-a3-8bit"))
        assertFalse(unsureWith("ivrit-large-v3-turbo-8bit"))
    }

    @Test
    fun `the way back to the newest line says how many came since`() = Localization.withLanguage(UILanguage.English) {
        assertEquals("To the last line", jumpToLatestTitle(0))
        assertEquals("1 new line", jumpToLatestTitle(1))
        assertEquals("4 new lines", jumpToLatestTitle(4))
    }

    @Test
    fun `new lines are counted from where she scrolled back, even past the two hundred kept, as on the iPhone`() {
        val segments = (1..200).map { line("line $it", committed = true) }
        show(PipelinePhase.Listening, segments)
        val countThen = CaptionState.screen.value.lineCount
        assertEquals(0, linesSince(CaptionState.screen.value.lineCount, countThen))
        show(PipelinePhase.Listening, segments + (201..203).map { line("line $it", committed = true) })
        assertEquals(3, linesSince(CaptionState.screen.value.lineCount, countThen))
        show(PipelinePhase.Listening, segments + (201..450).map { line("line $it", committed = true) })
        assertEquals(200, CaptionState.screen.value.lines.size)
        assertEquals(250, linesSince(CaptionState.screen.value.lineCount, countThen))
    }

    @Test
    fun `clearing starts the screen over, captions off and no lines`() {
        show(PipelinePhase.Listening, listOf(line("שלום", committed = true)))
        CaptionState.clear()
        assertEquals(PipelinePhase.Idle, CaptionState.screen.value.phase)
        assertEquals(emptyList(), CaptionState.screen.value.lines)
    }

    @Test
    fun `talk starting again after more than eight quiet seconds is counted for the screen to buzz, and clearing never is`() {
        fun showAt(now: Double, vararg lines: TranscriptSegment) =
            CaptionState.show(PipelinePhase.Listening, engine = null, interruptedBySystem = false, scheduledRetry = null, segments = lines.toList(), now = now)
        CaptionState.clear()
        val start = CaptionState.screen.value.speechResumed
        val hello = line("Hello", committed = true)
        val dinner = line("Dinner", committed = true)
        showAt(100.0, hello)
        showAt(120.0, hello)
        assertEquals(start, CaptionState.screen.value.speechResumed)
        showAt(121.0, hello, dinner)
        assertEquals(start + 1, CaptionState.screen.value.speechResumed)
        CaptionState.clear()
        assertEquals(start + 1, CaptionState.screen.value.speechResumed)
        showAt(200.0, dinner)
        assertEquals(start + 1, CaptionState.screen.value.speechResumed)
    }

    private fun said(text: String, at: Double) =
        TranscriptSegment(id = UUID.randomUUID(), text = text, isCommitted = true, startTimestamp = at, lastUpdateTimestamp = at)

    @Test
    fun `lines said while the screen was away are marked from the first of them on coming back, and the jump to them is offered until she has seen them`() {
        CaptionState.clear()
        val before = said("Before", at = 50.0)
        val first = said("While away", at = 150.0)
        val second = said("Still away", at = 200.0)
        CaptionState.screenLeft(100.0)
        show(PipelinePhase.Listening, listOf(before, first, second))
        assertNull(CaptionState.screen.value.away)
        CaptionState.screenReturned(400.0)
        assertEquals(AwayMark(first.id, count = 2, offersJump = true), CaptionState.screen.value.away)
        CaptionState.acknowledgeAwayLines()
        assertEquals(AwayMark(first.id, count = 2, offersJump = false), CaptionState.screen.value.away)
        show(PipelinePhase.Listening, listOf(before, first, second, said("Back", at = 450.0)))
        assertEquals(AwayMark(first.id, count = 2, offersJump = false), CaptionState.screen.value.away)
        CaptionState.clear()
        show(PipelinePhase.Listening, listOf(first, second))
        assertNull(CaptionState.screen.value.away)
    }

    @Test
    fun `the mark goes on the first missed line still kept on the screen, and on none once every missed line is gone from it`() {
        CaptionState.clear()
        CaptionState.screenLeft(100.0)
        CaptionState.screenReturned(400.0)
        val missed = (1..10).map { said("away $it", at = 100.0 + it) }
        val since = (1..195).map { said("back $it", at = 400.0 + it) }
        show(PipelinePhase.Listening, missed + since)
        assertEquals(AwayMark(missed[5].id, count = 10, offersJump = true), CaptionState.screen.value.away)
        show(PipelinePhase.Listening, missed + since + (1..10).map { said("later $it", at = 700.0 + it) })
        assertNull(CaptionState.screen.value.away)
        CaptionState.clear()
    }

    @Test
    fun `a line that starts five quiet minutes or more after the one before carries the gap, measured from it even when that one is no longer kept`() {
        val night = said("Good night", at = 1_000.0)
        val soon = said("Sleep well", at = 1_010.0)
        val morning = said("Good morning", at = 1_010.0 + CaptionLayout.QUIET_GAP_SECONDS)
        show(PipelinePhase.Listening, listOf(night, soon, morning))
        assertEquals(listOf(null, null, QuietGap(lastWordsAt = 1_010.0, resumedAt = 1_310.0)), CaptionState.screen.value.lines.map { it.afterQuiet })
        val since = (1..199).map { said("line $it", at = 1_310.0 + it) }
        show(PipelinePhase.Listening, listOf(night, soon, morning) + since)
        assertEquals(morning.id, CaptionState.screen.value.lines.first().id)
        assertEquals(QuietGap(lastWordsAt = 1_010.0, resumedAt = 1_310.0), CaptionState.screen.value.lines.first().afterQuiet)
        assertNull(CaptionState.screen.value.lines[1].afterQuiet)
    }

    @Test
    fun `the lock screen takes the newest lines the screen shows, named as the screen names them`() {
        fun said(text: String, voice: Int?, at: Double) =
            TranscriptSegment(id = UUID.randomUUID(), text = text, isCommitted = true, speakerClusterID = voice, startTimestamp = at, lastUpdateTimestamp = at + 2)
        val lines = listOf(said("Good morning", 0, 0.0), said("How did you sleep", 0, 3.0), said("Fine thanks", 1, 6.0))
        CaptionState.show(
            PipelinePhase.Listening, engine = null, interruptedBySystem = false, scheduledRetry = null, segments = lines, languageCode = "en",
            speakerName = { mapOf(0 to "Dana", 1 to "Speaker 2").getValue(it.speakerClusterID!!) },
        )
        val shown = CaptionState.lockScreenLines(2, LockScreenTextSize.Regular, namesShown = true, languageCode = "he")
        assertEquals(listOf("Dana", "Speaker 2"), shown.map { it.speaker })
        assertEquals(listOf("How did you sleep", "Fine thanks"), shown.map { it.text })
        assertEquals(listOf(5.0, 8.0), shown.map { it.lastUpdate })
        // The names are known, but she turned them off: the locked phone
        // names no one, as the screen and the iPhone's lock screen don't.
        assertEquals(listOf(null, null), CaptionState.lockScreenLines(2, LockScreenTextSize.Regular, namesShown = false, languageCode = "he").map { it.speaker })

        CaptionState.show(PipelinePhase.Listening, engine = null, interruptedBySystem = false, scheduledRetry = null, segments = lines)
        assertEquals(listOf(null, null), CaptionState.lockScreenLines(2, LockScreenTextSize.Regular, namesShown = true, languageCode = "he").map { it.speaker })
        CaptionState.clear()
        assertTrue(CaptionState.lockScreenLines(2, LockScreenTextSize.Regular, namesShown = true, languageCode = "he").isEmpty())
    }

    @Test
    fun `a new word redraws only its own line, and a fixed line shows its new words`() {
        CaptionState.clear()
        val said = line("OK, נתראה מחר", committed = true)
        val live = line("ועוד", committed = false)
        show(PipelinePhase.Listening, listOf(said, live))
        val before = CaptionState.screen.value.lines

        show(PipelinePhase.Listening, listOf(said, live.copy(text = "ועוד מילה")))
        val after = CaptionState.screen.value.lines
        assertSame(before[0], after[0])
        assertNotSame(before[1], after[1])
        assertEquals(CaptionLayout.displayText("ועוד מילה", "he"), after[1].text)

        val fixed = said.copy(text = "OK, נתראה מחרתיים")
        show(PipelinePhase.Listening, listOf(fixed, live.copy(text = "ועוד מילה")))
        val corrected = CaptionState.screen.value.lines
        assertEquals(CaptionLayout.displayText("OK, נתראה מחרתיים", "he"), corrected[0].text)
        assertEquals("\u200FOK, נתראה מחרתיים", corrected[0].copied)
        assertSame(after[1], corrected[1])

        CaptionState.markStarred(said.id, starred = true)
        show(PipelinePhase.Listening, listOf(fixed, live.copy(text = "ועוד מילה")))
        assertFalse(CaptionState.screen.value.lines[0].starred)
        CaptionState.clear()
    }

    @Test
    fun `sounds-only shows on the status, is not running captions, and keeps no screen awake`() = Localization.withLanguage(UILanguage.English) {
        CaptionState.clear()
        CaptionState.show(PipelinePhase.Paused, engine = null, interruptedBySystem = false, scheduledRetry = null, segments = emptyList(), soundsOnly = true)
        val screen = CaptionState.screen.value
        assertEquals("Listening for sounds only", screen.status.title)
        assertTrue(screen.soundsOnly)
        assertFalse(screen.captionsRunning)
        assertFalse(screen.keepsScreenOn(true, 1_000.0))
        CaptionState.show(PipelinePhase.Idle, engine = null, interruptedBySystem = false, scheduledRetry = null, segments = emptyList())
        assertFalse(CaptionState.screen.value.soundsOnly)
        CaptionState.clear()
    }

    @Test
    fun `sounds-only that hears nothing says so, and still counts as chosen so the phone keeps the microphone for it`() = Localization.withLanguage(UILanguage.English) {
        CaptionState.clear()
        CaptionState.soundAlertsNotWorking(false)
        val sounds = { again: Boolean ->
            CaptionState.show(PipelinePhase.Paused, engine = null, interruptedBySystem = false, scheduledRetry = null, segments = emptyList(), soundsOnly = true, soundsOnlyStartingAgain = again)
            CaptionState.screen.value
        }
        val staysUp = { screen: CaptionScreenState ->
            assertTrue(screen.soundsOnly)
            assertFalse(ServiceKeepAlive.ends(screen.phase, screen.pausedForSpeech, screen.soundsOnly, screen.pausedForRecording, screen.startsAgainAfterRecording))
        }
        sounds(false)
        CaptionState.soundAlertsNotWorking(true, microphoneSilent = true)
        assertEquals("Sound alerts aren’t working", CaptionState.screen.value.status.title)
        staysUp(CaptionState.screen.value)
        CaptionState.soundAlertsNotWorking(false)
        assertEquals("Listening for sounds only", CaptionState.screen.value.status.title)
        assertEquals("Sound alerts are starting again", sounds(true).status.title)
        staysUp(CaptionState.screen.value)
        assertEquals("Listening for sounds only", sounds(false).status.title)
        CaptionState.clear()
    }
}
