package com.arbelonson.ozen

import com.arbelonson.ozen.PhasePresentation.Action
import com.arbelonson.ozen.core.EnginePreparationProgress
import com.arbelonson.ozen.core.EngineUnavailability
import com.arbelonson.ozen.core.HomeServer
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.core.PipelineFailure
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.ScheduledRetry
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.arbelonson.ozen.core.TranslationTable
import com.arbelonson.ozen.core.CloudKeyCheck
import com.arbelonson.ozen.core.CloudSpeechError
import com.arbelonson.ozen.core.tr
import java.io.File
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue

/**
 * The status line is the only thing that tells the person what the app is
 * doing, so what it says for each state is pinned down here.
 */
class PhasePresentationTest {
    @Test fun homeConnectionStatus() {
        val file = File(System.getProperty("ozen.fixtures"), "logic/home-question.json")
        for ((detail, words) in Json.decodeFromString<List<List<String>>>(file.readText())) {
            val kind = if (detail == HomeServer.WAITING_APPROVAL) EngineUnavailability.Kind.HomeServerUnreachable
                       else EngineUnavailability.Kind.HomeServerRejected
            Localization.withLanguage(UILanguage.English) {
                val stopped = present(failure(EngineUnavailability(kind, detail)), TranscriptionEngineKind.HomeServer, offerBackup = true)
                assertEquals(words, stopped.title)
                val listening = present(
                    PipelinePhase.Listening, TranscriptionEngineKind.WhisperKit, coveringForCloud = true,
                    coveredEngine = TranscriptionEngineKind.HomeServer, coverReason = kind, coverDetail = detail,
                )
                assertTrue(listening.detail?.contains(words) == true)
            }
        }
    }

    private fun failure(why: EngineUnavailability): PipelinePhase =
        PipelinePhase.Failed(PipelineFailure(PipelineFailure.Kind.EngineUnavailable, "", why))

    private fun unavailable(kind: EngineUnavailability.Kind, downloadMegabytes: Int? = null, missingMegabytes: Int? = null) =
        EngineUnavailability(kind, "", downloadMegabytes, missingMegabytes)

    private fun present(
        phase: PipelinePhase,
        engine: TranscriptionEngineKind?,
        interruptedBySystem: Boolean = false,
        scheduledRetry: ScheduledRetry? = null,
        downloadSecondsRemaining: Double? = null,
        pausedForSpeech: Boolean = false,
        pausedForRecording: Boolean = false,
        soundAlertsPaused: Boolean = false,
        coveringForCloud: Boolean = false,
        coveredEngine: TranscriptionEngineKind? = null,
        coverReason: EngineUnavailability.Kind? = null,
        offerBackup: Boolean = false,
        soundsOnly: Boolean = false,
        builtInOffered: Boolean = false,
        modelGettingReady: Boolean = false,
        modelJustReady: Boolean = false,
        coverDetail: String? = null,
        spokenLanguage: UILanguage = UILanguage.Hebrew,
        coveredByStarterModel: Boolean = false,
        soundAlertsNotWorking: Boolean = false,
        soundsOnlyStartingAgain: Boolean = false,
    ) = PhasePresentation(
        phase, engine, interruptedBySystem, scheduledRetry, downloadSecondsRemaining,
        pausedForSpeech, coveringForCloud, coveredEngine, coverReason, offerBackup, soundsOnly = soundsOnly,
        builtInOffered = builtInOffered, modelGettingReady = modelGettingReady, modelJustReady = modelJustReady,
        coverDetail = coverDetail, spokenLanguage = spokenLanguage, pausedForRecording = pausedForRecording, soundAlertsPaused = soundAlertsPaused,
        coveredByStarterModel = coveredByStarterModel, soundAlertsNotWorking = soundAlertsNotWorking,
        soundsOnlyStartingAgain = soundsOnlyStartingAgain,
    )

    @Test
    fun busyMicrophoneGivesAnActionInEveryLanguage() {
        for (language in UILanguage.entries) {
            Localization.withLanguage(language) {
                val screen = CaptionScreenState(phase = PipelinePhase.Listening, interruptedBySystem = true)
                val trying = screen.copy(microphoneReply = PhasePresentation.MicrophoneReply.Trying).status
                val busy = screen.copy(microphoneReply = PhasePresentation.MicrophoneReply.Busy).status
                assertNotEquals(screen.status.title, trying.title)
                assertNotEquals(trying.title, busy.title)
                assertEquals(Action.Retry, busy.action)
                assertTrue(!busy.detail.isNullOrBlank())
                assertEquals(language == UILanguage.English, busy.title == "Another app still has the microphone")
                assertEquals(language == UILanguage.English, busy.detail == "End the call or close that app, then tap again.")
            }
        }
    }

    @Test
    fun interruptedScreenAlwaysHasAWayBack() {
        val file = File(System.getProperty("ozen.fixtures"), "logic/call-retry.json")
        for (item in Json.parseToJsonElement(file.readText()).jsonObject.getValue("cases").jsonArray) {
            val row = item.jsonObject
            val phase = when (row.getValue("phase").jsonPrimitive.content) {
                "idle" -> PipelinePhase.Idle
                "paused" -> PipelinePhase.Paused
                "starting" -> PipelinePhase.StartingAudio
                "listening" -> PipelinePhase.Listening
                else -> error("Unknown phase")
            }
            val status = CaptionScreenState(
                phase = phase,
                interruptedBySystem = true,
                pausedForSpeech = row.getValue("speech").jsonPrimitive.boolean,
                soundsOnly = row.getValue("sounds").jsonPrimitive.boolean,
            ).status
            assertEquals(row.getValue("callStatus").jsonPrimitive.boolean, status.systemImage == "phone.fill", item.toString())
            assertNotEquals(Action.None, status.action, item.toString())
        }
    }

    @Test
    fun `a spoken language the engine lacks is named as chosen, not always Hebrew`() {
        val phase = failure(unavailable(EngineUnavailability.Kind.LanguageNotSupportedOnDevice))
        for (language in listOf(UILanguage.French, UILanguage.English, UILanguage.ChineseSimplified)) {
            val title = present(phase, TranscriptionEngineKind.AppleSpeech, spokenLanguage = language).title
            val engineName = tr("זיהוי הדיבור המובנה בטלפון", "The phone’s built-in recognition")
            assertEquals(
                tr("%1 לא זמין בשפה %2 במכשיר הזה", "%1 isn’t available in %2 on this device", listOf(engineName, language.spokenName)),
                title,
            )
        }
    }

    @Test
    fun `a call only promises captions back when it interrupted them, not ones she paused or stopped`() {
        val call = present(PipelinePhase.Listening, TranscriptionEngineKind.WhisperKit, interruptedBySystem = true)
        assertEquals("phone.fill", call.systemImage)
        assertEquals(
            call.title,
            present(PipelinePhase.Paused, TranscriptionEngineKind.WhisperKit, interruptedBySystem = true, pausedForSpeech = true).title,
        )
        assertEquals(
            call.title,
            present(PipelinePhase.StartingAudio, TranscriptionEngineKind.WhisperKit, interruptedBySystem = true).title,
        )

        val paused = present(PipelinePhase.Paused, TranscriptionEngineKind.WhisperKit, interruptedBySystem = true)
        assertEquals(paused.title, present(PipelinePhase.Paused, TranscriptionEngineKind.WhisperKit, interruptedBySystem = false).title)
        assertNotEquals(call.title, paused.title)
        val off = present(PipelinePhase.Idle, TranscriptionEngineKind.WhisperKit, interruptedBySystem = true)
        assertEquals(off.title, present(PipelinePhase.Idle, TranscriptionEngineKind.WhisperKit, interruptedBySystem = false).title)
    }

    @Test
    fun `a call does not cover a failure nothing will retry, those captions do not come back when it ends`() {
        val call = present(PipelinePhase.Listening, TranscriptionEngineKind.WhisperKit, interruptedBySystem = true)
        val keyNeeded = failure(unavailable(EngineUnavailability.Kind.CloudKeyNeeded))
        val duringCall = present(keyNeeded, TranscriptionEngineKind.Cloud, interruptedBySystem = true)
        assertNotEquals(call.title, duringCall.title)
        assertEquals(present(keyNeeded, TranscriptionEngineKind.Cloud, interruptedBySystem = false).title, duringCall.title)
        assertEquals(Action.OpenEngineSettings, duringCall.action)

        val noMicrophone = PipelinePhase.Failed(PipelineFailure(PipelineFailure.Kind.MicrophonePermissionDenied, ""))
        assertEquals(Action.OpenSystemSettings, present(noMicrophone, null, interruptedBySystem = true).action)

        val retrying = present(
            PipelinePhase.Failed(PipelineFailure(PipelineFailure.Kind.AudioSessionFailed, "")),
            TranscriptionEngineKind.WhisperKit,
            interruptedBySystem = true,
            scheduledRetry = ScheduledRetry(0.0, 1),
        )
        assertEquals(call.title, retrying.title)
    }

    @Test
    fun `waiting for Wi-Fi says the size, and a tap asks before using cellular data`() {
        val presentation = present(
            failure(unavailable(EngineUnavailability.Kind.WaitingForWiFi, downloadMegabytes = 626)),
            TranscriptionEngineKind.WhisperKit,
        )
        assertEquals(Action.ConfirmCellularDownload, presentation.action)
        assertTrue(presentation.detail?.contains("626 MB") == true)
        assertFalse(presentation.isBusy)
    }

    @Test
    fun `waiting for Wi-Fi promises the download only on Wi-Fi that will take it, not a hotspot or a limited one`() {
        Localization.withLanguage(UILanguage.English) {
            val detail = present(
                failure(unavailable(EngineUnavailability.Kind.WaitingForWiFi, downloadMegabytes = 626)),
                TranscriptionEngineKind.WhisperKit,
            ).detail.orEmpty()
            assertTrue("data limit" in detail || "hotspot" in detail, detail)
        }
    }

    @Test
    fun `the mobile data question says captions need the model, and when Wi-Fi starts it on its own`() {
        Localization.withLanguage(UILanguage.English) {
            val body = CellularDownloadTexts.body(626)
            assertTrue("Captions need" in body && "language model" in body, body)
            assertTrue("626\u00A0MB" in body, body)
            assertTrue("hotspot" in body && "data limit" in body, body)
            assertTrue("language model" in CellularDownloadTexts.title && "mobile data" in CellularDownloadTexts.title, CellularDownloadTexts.title)
            assertTrue("A few hundred MB" in CellularDownloadTexts.body(null))
        }
    }

    @Test
    fun `with the built-in recognition on offer, waiting for Wi-Fi offers captions right now and still says which Wi-Fi downloads`() {
        Localization.withLanguage(UILanguage.English) {
            val presentation = present(
                failure(unavailable(EngineUnavailability.Kind.WaitingForWiFi, downloadMegabytes = 626)),
                TranscriptionEngineKind.WhisperKit,
                builtInOffered = true,
            )
            assertEquals(Action.CaptionsWhileWaiting, presentation.action)
            val detail = presentation.detail.orEmpty()
            assertTrue("626\u00A0MB" in detail, detail)
            assertTrue("data limit" in detail, detail)
            assertTrue("Tap for captions right now" in detail, detail)
            assertEquals("Start captions", statusAction(presentation.action)?.first)
            assertEquals(
                Action.ConfirmCellularDownload,
                present(failure(unavailable(EngineUnavailability.Kind.WaitingForWiFi, downloadMegabytes = 626)), TranscriptionEngineKind.WhisperKit).action,
            )
        }
    }

    @Test
    fun `the waiting question with the built-in on offer says what it is and that the model takes over by itself`() {
        Localization.withLanguage(UILanguage.English) {
            val body = CellularDownloadTexts.bodyWithBuiltIn(626)
            assertFalse("Captions need" in body, body)
            assertTrue("626\u00A0MB" in body && "hotspot" in body && "data limit" in body, body)
            assertTrue("A few hundred MB" in CellularDownloadTexts.bodyWithBuiltIn(null))
            assertTrue("built-in recognition can write captions" in body && "stays on the phone" in body && "switch to it on their own" in body, body)
            assertTrue("Waiting for Wi" in CellularDownloadTexts.titleWithBuiltIn)
            assertTrue("built-in recognition" in CellularDownloadTexts.builtInButton)
            assertTrue("mobile data" in CellularDownloadTexts.downloadButtonWithBuiltIn)
        }
    }

    @Test
    fun `captions from the small starter model say so, not the built-in recognition`() {
        Localization.withLanguage(UILanguage.English) {
            fun covering(gettingReady: Boolean) = present(
                PipelinePhase.Listening,
                TranscriptionEngineKind.WhisperKit,
                coveringForCloud = true,
                coveredEngine = TranscriptionEngineKind.WhisperKit,
                coverReason = EngineUnavailability.Kind.WaitingForWiFi,
                modelGettingReady = gettingReady,
                coveredByStarterModel = true,
            )
            assertEquals("With a small starter model until the model you chose downloads over Wi‑Fi · Tap to pause", covering(false).detail)
            assertEquals("With a small starter model while the model you chose gets ready · Tap to pause", covering(true).detail)
            assertEquals(Action.Pause, covering(true).action)
        }
    }

    @Test
    fun `captions from the built-in recognition say so, and when the model takes over, the line says it is ready`() {
        Localization.withLanguage(UILanguage.English) {
            fun covering(gettingReady: Boolean) = present(
                PipelinePhase.Listening,
                TranscriptionEngineKind.AppleSpeech,
                coveringForCloud = true,
                coveredEngine = TranscriptionEngineKind.WhisperKit,
                coverReason = EngineUnavailability.Kind.WaitingForWiFi,
                modelGettingReady = gettingReady,
            )
            assertEquals("With the phone’s built-in recognition until the model downloads over Wi‑Fi · Tap to pause", covering(false).detail)
            assertEquals("With the phone’s built-in recognition while the model gets ready · Tap to pause", covering(true).detail)
            assertEquals(Action.Pause, covering(false).action)

            val ready = present(PipelinePhase.Listening, TranscriptionEngineKind.WhisperKit, modelJustReady = true)
            assertEquals("The model is ready, captions continue with it · Tap to pause", ready.detail)
            assertEquals(Action.Pause, ready.action)
            assertEquals("Tap to pause", present(PipelinePhase.Listening, TranscriptionEngineKind.WhisperKit).detail)
        }
    }

    @Test
    fun `on Android the built-in recognition is the phone's, never Apple's`() {
        Localization.withLanguage(UILanguage.English) {
            for (kind in EngineUnavailability.Kind.entries) {
                val presentation = present(failure(unavailable(kind, downloadMegabytes = 626)), TranscriptionEngineKind.AppleSpeech)
                val said = listOfNotNull(presentation.title, presentation.detail).joinToString(" ")
                assertFalse("Apple" in said, "$kind: $said")
            }
            assertFalse("Apple" in TranscriptionEngineKind.AppleSpeech.displayName(UILanguage.English))
        }
    }

    @Test
    fun `an unknown model size is left out rather than shown as 0 MB`() {
        val presentation = present(
            failure(unavailable(EngineUnavailability.Kind.WaitingForWiFi, downloadMegabytes = 0)),
            TranscriptionEngineKind.WhisperKit,
        )
        assertTrue(presentation.detail?.contains("MB") == false)
    }

    @Test
    fun `a full phone says how much room to free, and a tap opens the model choice`() {
        val presentation = present(
            failure(unavailable(EngineUnavailability.Kind.NotEnoughStorage, downloadMegabytes = 626, missingMegabytes = 1_300)),
            TranscriptionEngineKind.WhisperKit,
        )
        assertEquals(Action.OpenEngineSettings, presentation.action)
        assertTrue(presentation.detail?.contains(PhasePresentation.sizeText(1_300)) == true)
        assertEquals(PhaseTint.Problem, presentation.tint)
    }

    @Test
    fun `a phone without enough memory for the model says so, and a tap opens the model choice for a lighter one`() {
        val state = unavailable(EngineUnavailability.Kind.NotEnoughMemory)
        Localization.withLanguage(UILanguage.English) {
            val presentation = present(failure(state), TranscriptionEngineKind.WhisperKit)
            assertEquals("This phone doesn’t have enough memory for this model", presentation.title)
            assertEquals("Tap to choose a lighter model", presentation.detail)
            assertEquals(Action.OpenEngineSettings, presentation.action)
            assertEquals(PhaseTint.Problem, presentation.tint)
        }
        Localization.withLanguage(UILanguage.Hebrew) {
            val presentation = present(failure(state), TranscriptionEngineKind.WhisperKit)
            assertEquals("אין בטלפון הזה מספיק זיכרון למודל הזה", presentation.title)
            assertEquals("הקישו כדי לבחור מודל קל יותר", presentation.detail)
        }
    }

    @Test
    fun `a full phone says how much to free and then offers a smaller model, word for word`() {
        val state = unavailable(EngineUnavailability.Kind.NotEnoughStorage, downloadMegabytes = 626, missingMegabytes = 1_300)
        val size = PhasePresentation.sizeText(1_300)
        Localization.withLanguage(UILanguage.English) {
            assertEquals(
                "Need to free up $size more · Or tap to choose a smaller model",
                present(failure(state), TranscriptionEngineKind.WhisperKit).detail,
            )
        }
        Localization.withLanguage(UILanguage.Hebrew) {
            assertEquals(
                "צריך לפנות עוד $size · או הקישו כדי לבחור מודל קטן יותר",
                present(failure(state), TranscriptionEngineKind.WhisperKit).detail,
            )
        }
    }

    @Test
    fun `a picked microphone that stopped sending sound is named, word for word`() {
        val named = PipelinePhase.Failed(PipelineFailure(PipelineFailure.Kind.AudioSessionFailed, "", inputName = "Lapel Pro"))
        val unnamed = PipelinePhase.Failed(PipelineFailure(PipelineFailure.Kind.AudioSessionFailed, ""))
        assertEquals(Action.Retry, present(named, TranscriptionEngineKind.WhisperKit).action)
        Localization.withLanguage(UILanguage.English) {
            assertEquals("Lapel Pro isn’t responding", present(named, TranscriptionEngineKind.WhisperKit).title)
            assertEquals("The microphone isn’t responding", present(unnamed, TranscriptionEngineKind.WhisperKit).title)
        }
        Localization.withLanguage(UILanguage.Hebrew) {
            assertEquals("המיקרופון ⁨Lapel Pro⁩ לא מגיב", present(named, TranscriptionEngineKind.WhisperKit).title)
        }
        for (language in UILanguage.entries - listOf(UILanguage.English, UILanguage.Hebrew)) {
            Localization.withLanguage(language) {
                val title = present(named, TranscriptionEngineKind.WhisperKit).title
                val words = TranslationTable.lookup("%1 isn’t responding", language)?.replace("%1", "")?.trim()
                assertTrue(!words.isNullOrEmpty() && words in title && "Lapel Pro" in title, "$language: $title")
            }
        }
    }

    @Test
    fun `a model that will not load offers a retry and a smaller model in Settings, word for word`() {
        val state = unavailable(EngineUnavailability.Kind.ModelLoadFailed)
        val presentation = present(failure(state), TranscriptionEngineKind.WhisperKit)
        assertEquals(Action.Retry, presentation.action)
        assertEquals(PhaseTint.Problem, presentation.tint)
        Localization.withLanguage(UILanguage.English) {
            assertEquals(
                "Tap to try again, or choose a smaller model in Settings",
                present(failure(state), TranscriptionEngineKind.WhisperKit).detail,
            )
        }
        Localization.withLanguage(UILanguage.Hebrew) {
            assertEquals(
                "הקישו כדי לנסות שוב, או בחרו מודל קטן יותר בהגדרות",
                present(failure(state), TranscriptionEngineKind.WhisperKit).detail,
            )
        }
    }

    @Test
    fun `every other language shows its table wording for both smaller model lines`() {
        val lines = listOf(
            unavailable(EngineUnavailability.Kind.NotEnoughStorage, downloadMegabytes = 626) to "Or tap to choose a smaller model",
            unavailable(EngineUnavailability.Kind.ModelLoadFailed) to "Tap to try again, or choose a smaller model in Settings",
        )
        for (language in UILanguage.entries - listOf(UILanguage.English, UILanguage.Hebrew)) {
            Localization.withLanguage(language) {
                for ((state, english) in lines) {
                    assertEquals(
                        TranslationTable.lookup(english, language),
                        present(failure(state), TranscriptionEngineKind.WhisperKit).detail,
                        "$language ${state.kind}",
                    )
                }
            }
        }
    }

    @Test
    fun `a full phone that cannot say how much to free offers only the smaller model, with no stray separator`() {
        for (missing in listOf(null, 0)) {
            val state = unavailable(EngineUnavailability.Kind.NotEnoughStorage, downloadMegabytes = 626, missingMegabytes = missing)
            Localization.withLanguage(UILanguage.English) {
                assertEquals("Or tap to choose a smaller model", present(failure(state), TranscriptionEngineKind.WhisperKit).detail, "english, missing $missing")
            }
            Localization.withLanguage(UILanguage.Hebrew) {
                assertEquals("או הקישו כדי לבחור מודל קטן יותר", present(failure(state), TranscriptionEngineKind.WhisperKit).detail, "hebrew, missing $missing")
            }
        }
    }

    @Test
    fun `a model that is not on the phone says so, not that a download failed or that the internet is to blame`() {
        val missing = present(failure(unavailable(EngineUnavailability.Kind.ModelNotOnDevice)), TranscriptionEngineKind.WhisperKit)
        val downloadFailed = present(failure(unavailable(EngineUnavailability.Kind.ModelDownloadFailed)), TranscriptionEngineKind.WhisperKit)
        assertNotEquals(downloadFailed.title, missing.title)
        assertFalse(missing.title.contains("הורדת") || missing.detail.orEmpty().contains("אינטרנט"))
        assertTrue(missing.detail?.contains("ממי שהגדיר את הטלפון") == true)
        assertEquals(Action.OpenEngineSettings, missing.action)
        assertEquals(PhaseTint.Problem, missing.tint)
    }

    @Test
    fun `cloud captions without a usable key or credit send the person to Settings, no internet offers a retry`() {
        val key = present(failure(unavailable(EngineUnavailability.Kind.CloudKeyNeeded)), TranscriptionEngineKind.Cloud)
        val credit = present(failure(unavailable(EngineUnavailability.Kind.CloudOutOfCredit)), TranscriptionEngineKind.Cloud)
        val offline = present(failure(unavailable(EngineUnavailability.Kind.NoInternet)), TranscriptionEngineKind.Cloud)
        assertEquals(Action.OpenEngineSettings, key.action)
        assertTrue(!key.title.contains("OpenRouter") && key.title.contains("בענן"))
        assertEquals(Action.OpenEngineSettings, credit.action)
        assertEquals(Action.Retry, offline.action)
        assertFalse(key.isBusy)
    }

    @Test
    fun `what only the person who set up the phone can fix tells her to ask them, and no engine name reaches her in English`() {
        val kinds = listOf(
            EngineUnavailability.Kind.CloudKeyNeeded,
            EngineUnavailability.Kind.CloudOutOfCredit,
            EngineUnavailability.Kind.HomeServerRejected,
        )
        for (kind in kinds) {
            val shown = present(failure(unavailable(kind)), TranscriptionEngineKind.Cloud)
            assertTrue(shown.detail?.contains("ממי שהגדיר את הטלפון") == true, "$kind")
            assertEquals(Action.OpenEngineSettings, shown.action)
        }
        val phone = present(failure(unavailable(EngineUnavailability.Kind.Other)), TranscriptionEngineKind.WhisperKit)
        assertFalse(phone.title.contains("Whisper"))
    }

    @Test
    fun `the phone's own model covering for the cloud still reads as listening, and says why`() {
        val covering = present(PipelinePhase.Listening, TranscriptionEngineKind.WhisperKit, coveringForCloud = true)
        val plain = present(PipelinePhase.Listening, TranscriptionEngineKind.WhisperKit)
        assertEquals(plain.title, covering.title)
        assertEquals(Action.Pause, covering.action)
        assertEquals(PhaseTint.Active, covering.tint)
        assertNotEquals(plain.detail, covering.detail)
        assertTrue(covering.detail?.contains("בענן") == true)
    }

    @Test
    fun `a home computer that turned the phone away is named by why, pairing changed, no code or code refused`() {
        fun shown(detail: String) = present(
            failure(EngineUnavailability(EngineUnavailability.Kind.HomeServerRejected, detail)),
            TranscriptionEngineKind.HomeServer,
        )
        assertEquals(HomeServer.pairingChangedText(), shown("certificate did not match").title)
        assertEquals(HomeServer.rejectionTitle("no pairing code"), shown("no pairing code").title)
        assertEquals(HomeServer.rejectionTitle("pairing code refused"), shown("pairing code refused").title)
        assertNotEquals(shown("certificate did not match").title, shown("pairing code refused").title)
        fun covering(detail: String) = present(
            PipelinePhase.Listening, TranscriptionEngineKind.WhisperKit,
            coveringForCloud = true, coveredEngine = TranscriptionEngineKind.HomeServer,
            coverReason = EngineUnavailability.Kind.HomeServerRejected, coverDetail = detail,
        )
        assertEquals(HomeServer.rejectedCoverDetail("certificate did not match"), covering("certificate did not match").detail)
        assertNotEquals(covering("certificate did not match").detail, covering("pairing code refused").detail)
    }

    @Test
    fun `covering for the home computer says whether it could not be reached or refused the pairing code`() {
        fun covering(reason: EngineUnavailability.Kind) = present(
            PipelinePhase.Listening, TranscriptionEngineKind.WhisperKit,
            coveringForCloud = true, coveredEngine = TranscriptionEngineKind.HomeServer, coverReason = reason,
        )
        val unreachable = covering(EngineUnavailability.Kind.HomeServerUnreachable)
        val refused = covering(EngineUnavailability.Kind.HomeServerRejected)
        assertTrue(unreachable.detail?.contains("אין חיבור למחשב בבית") == true)
        assertTrue(refused.detail?.contains("קוד הצימוד") == true)
        assertTrue(refused.action == Action.Pause && refused.tint == PhaseTint.Active)
        assertTrue(refused.detail?.contains("ממי שהגדיר את הטלפון") == true)
        assertTrue(!refused.detailFitsInStatus && !unreachable.detailFitsInStatus)
    }

    @Test
    fun `a plain ws address out on the internet sends her to Settings for the wss one, not to check a computer that may well be on`() {
        val plain = failure(EngineUnavailability(EngineUnavailability.Kind.HomeServerUnreachable, HomeServer.NEEDS_ENCRYPTION))
        for (offerBackup in listOf(false, true)) {
            val shown = present(plain, TranscriptionEngineKind.HomeServer, offerBackup = offerBackup)
            assertTrue(shown.detail?.contains("wss://") == true, "${shown.detail}")
            assertEquals(Action.OpenEngineSettings, shown.action)
        }
    }

    @Test
    fun `a saved code that would not open is named on the screen and in the cover line, with no talk of the computer or pairing again`() {
        val why = EngineUnavailability(EngineUnavailability.Kind.HomeServerUnreachable, HomeServer.CODE_NOT_OPENED)
        Localization.withLanguage(UILanguage.English) {
            val shown = present(failure(why), TranscriptionEngineKind.HomeServer)
            assertEquals("The phone couldn’t open its saved pairing code", shown.title)
            assertEquals("If this keeps happening, restart the phone · Tap to try again", shown.detail)
            assertEquals(Action.Retry, shown.action)
            val covering = present(
                PipelinePhase.Listening, TranscriptionEngineKind.WhisperKit,
                coveringForCloud = true, coveredEngine = TranscriptionEngineKind.HomeServer,
                coverReason = EngineUnavailability.Kind.HomeServerUnreachable, coverDetail = why.detail,
            )
            assertEquals("The phone couldn’t open its saved pairing code · Tap to pause", covering.detail)
            val backup = present(failure(why), TranscriptionEngineKind.HomeServer, offerBackup = true)
            assertEquals(Action.OpenBackupSettings, backup.action)
            assertEquals("If this keeps happening, restart the phone · Tap to add a backup on the phone", backup.detail)
            val retrying = present(failure(why), TranscriptionEngineKind.HomeServer, scheduledRetry = ScheduledRetry(0.0, 1), offerBackup = true)
            assertEquals(Action.OpenBackupSettings, retrying.action)
            assertEquals("If this keeps happening, restart the phone · Trying again on its own · Tap to add a backup on the phone", retrying.detail)
        }
    }

    @Test
    fun `a computer that answered wrongly is named on the screen and in the cover line, and still retried`() {
        val why = EngineUnavailability(EngineUnavailability.Kind.HomeServerUnreachable, HomeServer.ANSWERED_WRONGLY_PREFIX + "server said bad_request hello expected")
        val shown = present(failure(why), TranscriptionEngineKind.HomeServer)
        assertEquals(HomeServer.answeredWronglyText(), shown.title)
        assertEquals(Action.Retry, shown.action)
        val busy = EngineUnavailability(EngineUnavailability.Kind.HomeServerUnreachable, HomeServer.BUSY_PREFIX + " ")
        val busyShown = present(failure(busy), TranscriptionEngineKind.HomeServer)
        assertEquals(HomeServer.busyText(), busyShown.title)
        assertEquals(Action.Retry, busyShown.action)
        val covering = present(
            PipelinePhase.Listening, TranscriptionEngineKind.WhisperKit,
            coveringForCloud = true, coveredEngine = TranscriptionEngineKind.HomeServer,
            coverReason = EngineUnavailability.Kind.HomeServerUnreachable, coverDetail = why.detail,
        )
        assertEquals(HomeServer.addressCoverDetail(why.detail), covering.detail)
        val backup = present(failure(why), TranscriptionEngineKind.HomeServer, offerBackup = true)
        assertEquals(Action.OpenBackupSettings, backup.action)
        assertFalse(backup.detail?.contains("check") == true, "${backup.detail}")
    }

    @Test
    fun `a computer that cannot caption the language names it on the screen and in the cover line, and sends her to the engine settings`() {
        val why = EngineUnavailability(EngineUnavailability.Kind.HomeServerUnreachable, HomeServer.UNSUPPORTED_LANGUAGE)
        val shown = present(failure(why), TranscriptionEngineKind.HomeServer, spokenLanguage = UILanguage.Spanish)
        assertEquals(HomeServer.languageNotCoveredTitle(UILanguage.Spanish), shown.title)
        assertEquals(Action.OpenEngineSettings, shown.action)
        val covering = present(
            PipelinePhase.Listening, TranscriptionEngineKind.WhisperKit,
            coveringForCloud = true, coveredEngine = TranscriptionEngineKind.HomeServer,
            coverReason = EngineUnavailability.Kind.HomeServerUnreachable, coverDetail = why.detail, spokenLanguage = UILanguage.Spanish,
        )
        assertEquals(HomeServer.languageCoverDetail(why.detail, UILanguage.Spanish), covering.detail)
        val backup = present(failure(why), TranscriptionEngineKind.HomeServer, offerBackup = true, spokenLanguage = UILanguage.Spanish)
        assertEquals(Action.OpenBackupSettings, backup.action)
    }

    @Test
    fun `no saved address keeps its advice and Settings button with a backup offered or a retry scheduled`() {
        val phase = failure(EngineUnavailability(EngineUnavailability.Kind.HomeServerUnreachable, "no valid server address"))
        val bare = present(phase, TranscriptionEngineKind.HomeServer)
        assertEquals(Action.OpenEngineSettings, bare.action)
        for ((backup, retry) in listOf(true to false, false to true, true to true)) {
            val shown = present(
                phase, TranscriptionEngineKind.HomeServer, offerBackup = backup,
                scheduledRetry = if (retry) ScheduledRetry(0.0, 1) else null,
            )
            assertEquals(bare.detail, shown.detail, "backup $backup retry $retry")
            assertEquals(Action.OpenEngineSettings, shown.action, "backup $backup retry $retry")
            assertFalse(shown.isBusy)
        }
    }

    @Test
    fun `a short hint stays in the status button, a long one gets its own line rather than being cut off`() {
        val listening = present(PipelinePhase.Listening, TranscriptionEngineKind.WhisperKit)
        val paused = present(PipelinePhase.Paused, TranscriptionEngineKind.WhisperKit)
        val setUp = present(failure(unavailable(EngineUnavailability.Kind.HomeServerRejected)), TranscriptionEngineKind.HomeServer)
        assertTrue(listening.detailFitsInStatus && paused.detailFitsInStatus)
        assertFalse(setUp.detailFitsInStatus)
        val nothing = present(PipelinePhase.StartingAudio, TranscriptionEngineKind.WhisperKit)
        assertTrue(nothing.detail == null && nothing.detailFitsInStatus)
    }

    @Test
    fun `covering for the cloud names what only the family can fix, and the button still pauses as on the iPhone`() {
        fun covering(reason: EngineUnavailability.Kind) = present(
            PipelinePhase.Listening, TranscriptionEngineKind.WhisperKit,
            coveringForCloud = true, coveredEngine = TranscriptionEngineKind.Cloud, coverReason = reason,
        )
        val noKey = covering(EngineUnavailability.Kind.CloudKeyNeeded)
        val noCredit = covering(EngineUnavailability.Kind.CloudOutOfCredit)
        val offline = covering(EngineUnavailability.Kind.NoInternet)
        assertTrue(noKey.detail?.contains("OpenRouter") == false && noKey.detail?.contains("ממי שהגדיר את הטלפון") == true)
        assertTrue(noKey.action == Action.Pause && noKey.tint == PhaseTint.Active)
        assertTrue(noCredit.detail?.contains("הקרדיט") == true)
        assertTrue(noCredit.action == Action.Pause && noCredit.tint == PhaseTint.Active)
        assertEquals(Action.Pause, offline.action)
        assertTrue(offline.detail?.contains("בענן") == true)
    }

    @Test
    fun `paused while the phone talks says so, and that captions come back by themselves`() {
        val speaking = present(PipelinePhase.Paused, TranscriptionEngineKind.WhisperKit, pausedForSpeech = true)
        assertEquals("הטלפון מדבר", speaking.title)
        assertEquals(Action.StopSpeaking, speaking.action)
        assertEquals("הכתוביות ימשיכו לבד כשהטלפון יסיים לדבר", speaking.stateDetail)
        assertTrue(speaking.detail?.contains("הקישו כדי לעצור אותו") == true)
        val byHand = present(PipelinePhase.Paused, TranscriptionEngineKind.WhisperKit)
        assertEquals("מושהה", byHand.title)
        assertEquals("הקישו כדי להמשיך", byHand.detail)
        assertEquals("הכתוביות כבויות", present(PipelinePhase.Idle, TranscriptionEngineKind.WhisperKit).title)
    }

    @Test
    fun `sizes read as MB below a gigabyte and as GB with one decimal above`() {
        assertEquals("450 MB", PhasePresentation.sizeText(450))
        assertEquals("999 MB", PhasePresentation.sizeText(999))
        assertEquals("1.0 GB", PhasePresentation.sizeText(1_000))
        assertEquals("1.3 GB", PhasePresentation.sizeText(1_300))
        assertEquals("1.4 GB", PhasePresentation.sizeText(1_301))
    }

    @Test
    fun `a phone call outranks every other state, and a tap tries to take the microphone back right now`() {
        val presentation = present(PipelinePhase.Listening, TranscriptionEngineKind.WhisperKit, interruptedBySystem = true)
        assertEquals(Action.Resume, presentation.action)
        assertEquals("phone.fill", presentation.systemImage)
        assertTrue(presentation.detail?.contains("לנסות עכשיו") == true)
    }

    @Test
    fun `the microphone taken away says a call or another app may have it, since either one pauses captions this way`() {
        Localization.withLanguage(UILanguage.English) {
            val presentation = present(PipelinePhase.Listening, TranscriptionEngineKind.WhisperKit, interruptedBySystem = true)
            assertEquals("Captions paused for a call or another app", presentation.title)
            assertEquals("They’ll continue on their own once the microphone is free · Tap to try now", presentation.detail)
        }
        Localization.withLanguage(UILanguage.Hebrew) {
            val presentation = present(PipelinePhase.Listening, TranscriptionEngineKind.WhisperKit, interruptedBySystem = true)
            assertEquals("הכתוביות מושהות בגלל שיחה או אפליקציה אחרת", presentation.title)
            assertEquals("הכתוביות ימשיכו לבד כשהמיקרופון יתפנה · הקישו כדי לנסות עכשיו", presentation.detail)
        }
    }

    @Test
    fun `a failure with a retry on the way says so and still lets her retry now`() {
        val presentation = present(
            PipelinePhase.Failed(PipelineFailure(PipelineFailure.Kind.AudioSessionFailed, "")),
            TranscriptionEngineKind.WhisperKit,
            scheduledRetry = ScheduledRetry(0.0, 1),
        )
        assertEquals(Action.Retry, presentation.action)
        assertTrue(presentation.isBusy)
        assertTrue(presentation.detail?.contains("מנסים שוב אוטומטית") == true)
    }

    @Test
    fun `a denied microphone sends her to the system settings, not to a retry that cannot work`() {
        val presentation = present(
            PipelinePhase.Failed(PipelineFailure(PipelineFailure.Kind.MicrophonePermissionDenied, "")),
            null,
        )
        assertEquals(Action.OpenSystemSettings, presentation.action)
    }

    @Test
    fun `listening pauses on tap, a download shows its progress`() {
        assertEquals(Action.Pause, present(PipelinePhase.Listening, TranscriptionEngineKind.WhisperKit).action)
        val downloading = present(
            PipelinePhase.PreparingEngine(EnginePreparationProgress(EnginePreparationProgress.Stage.DownloadingModel, fraction = 0.42, detail = "small")),
            TranscriptionEngineKind.WhisperKit,
        )
        assertEquals(0.42, downloading.progress)
        assertTrue(downloading.title.contains("42%"))

        val timed = present(
            PipelinePhase.PreparingEngine(EnginePreparationProgress(EnginePreparationProgress.Stage.DownloadingModel, fraction = 0.42, detail = "small")),
            TranscriptionEngineKind.WhisperKit,
            downloadSecondsRemaining = 200.0,
        )
        assertTrue(timed.detail?.startsWith("עוד כ־3 דקות · ") == true)
    }

    @Test
    fun `after the last byte the screen says the file is being checked, not a bar stuck at 100 percent`() {
        val checking = present(
            PipelinePhase.PreparingEngine(EnginePreparationProgress(EnginePreparationProgress.Stage.CheckingModel, detail = "small")),
            TranscriptionEngineKind.WhisperKit,
        )
        assertEquals("בודקים את הקובץ…", checking.title)
        assertNull(checking.progress)
        assertTrue(checking.isBusy)
    }

    @Test
    fun `the first load of a model says it is a wait of minutes, without promising it is the only one, later loads do not`() {
        val first = present(
            PipelinePhase.PreparingEngine(EnginePreparationProgress(EnginePreparationProgress.Stage.LoadingModel, detail = "small", isFirstTime = true)),
            TranscriptionEngineKind.WhisperKit,
        )
        val later = present(
            PipelinePhase.PreparingEngine(EnginePreparationProgress(EnginePreparationProgress.Stage.LoadingModel, detail = "small")),
            TranscriptionEngineKind.WhisperKit,
        )
        assertTrue(first.detail?.contains("כמה דקות") == true)
        assertTrue(first.detail?.contains("פעם אחת בלבד") == false)
        assertTrue(later.detail?.contains("כמה דקות") == false)
        assertNotEquals(later.title, first.title)
    }

    @Test
    fun `a load that has run long says it can take minutes, without promising it is the only time`() {
        val long = present(
            PipelinePhase.PreparingEngine(EnginePreparationProgress(EnginePreparationProgress.Stage.LoadingModel, detail = "small", isTakingLong = true)),
            TranscriptionEngineKind.WhisperKit,
        )
        val quick = present(
            PipelinePhase.PreparingEngine(EnginePreparationProgress(EnginePreparationProgress.Stage.LoadingModel, detail = "small")),
            TranscriptionEngineKind.WhisperKit,
        )
        assertNotEquals(quick.title, long.title)
        assertTrue(long.detail?.contains("כמה דקות") == true)
        assertTrue(long.detail?.contains("רק רגע") == false)
        assertTrue(long.detail?.contains("פעם אחת בלבד") == false)
    }

    @Test
    fun `time left reads as words, never falsely precise`() {
        assertEquals("עוד פחות מדקה", PhasePresentation.remainingText(20.0))
        assertEquals("עוד כדקה", PhasePresentation.remainingText(75.0))
        assertEquals("עוד כשתי דקות", PhasePresentation.remainingText(125.0))
        assertEquals("עוד כ־25 דקות", PhasePresentation.remainingText(1_500.0))
        assertEquals("עוד יותר משעה", PhasePresentation.remainingText(3_600.0))
    }

    @Test
    fun `a home computer that cannot be reached says to scan its QR code again and keeps the retry`() {
        Localization.withLanguage(UILanguage.English) {
            val shown = present(failure(unavailable(EngineUnavailability.Kind.HomeServerUnreachable)), TranscriptionEngineKind.HomeServer)
            assertEquals(Action.Retry, shown.action)
            assertEquals(HomeServer.unreachableDetail(), shown.detail)
            assertTrue(shown.detail?.contains("scan its QR code again") == true)
            assertTrue(shown.detail?.endsWith("Tap to try again") == true)
            val offered = present(failure(unavailable(EngineUnavailability.Kind.HomeServerUnreachable)), TranscriptionEngineKind.HomeServer, offerBackup = true)
            assertEquals(HomeServer.unreachableBackupDetail(), offered.detail)
        }
    }

    @Test
    fun `a home computer that cannot be reached, with no backup on the phone, points to the backup instead of only retrying`() {
        val phase = failure(unavailable(EngineUnavailability.Kind.HomeServerUnreachable))
        val plain = present(phase, TranscriptionEngineKind.HomeServer)
        assertEquals(Action.Retry, plain.action)
        val offered = present(phase, TranscriptionEngineKind.HomeServer, offerBackup = true)
        assertEquals(Action.OpenBackupSettings, offered.action)
        assertNotEquals(plain.detail, offered.detail)
        val retrying = present(
            phase, TranscriptionEngineKind.HomeServer,
            scheduledRetry = ScheduledRetry(0.0, 1), offerBackup = true,
        )
        assertEquals(Action.OpenBackupSettings, retrying.action)
        assertTrue(retrying.isBusy)
        val rejected = present(
            failure(unavailable(EngineUnavailability.Kind.HomeServerRejected)),
            TranscriptionEngineKind.HomeServer, offerBackup = true,
        )
        assertEquals(Action.OpenEngineSettings, rejected.action)
        assertTrue(rejected.detail?.contains("QR") == true)
    }

    @Test
    fun `a language the chosen service cannot caption says so, and the phone carries on while covering`() {
        val failed = present(failure(unavailable(EngineUnavailability.Kind.CloudLanguageNotCovered)), TranscriptionEngineKind.Cloud)
        assertEquals("השירות לא מתמלל את השפה הזו", failed.title)
        assertEquals("בחרו שירות אחר · הקישו כדי לפתוח את ההגדרות", failed.detail)
        assertEquals(Action.OpenEngineSettings, failed.action)
        val covering = present(
            PipelinePhase.Listening, TranscriptionEngineKind.WhisperKit,
            coveringForCloud = true, coveredEngine = TranscriptionEngineKind.Cloud,
            coverReason = EngineUnavailability.Kind.CloudLanguageNotCovered,
        )
        assertEquals("השירות הזה לא מתמלל את השפה הזו, ממשיכים בזיהוי שבטלפון · בחרו שירות אחר בהגדרות", covering.detail)
        assertEquals(Action.Pause, covering.action)
        assertEquals(PhaseTint.Active, covering.tint)
    }

    @Test
    fun `only sounds listened for say so, and a tap brings the captions back`() = Localization.withLanguage(UILanguage.English) {
        val idle = present(PipelinePhase.Idle, null, soundsOnly = true)
        assertEquals("Listening for sounds only", idle.title)
        assertEquals("Tap to bring captions back", idle.detail)
        assertEquals(Action.Start, idle.action)
        val paused = present(PipelinePhase.Paused, null, soundsOnly = true)
        assertEquals("Listening for sounds only", paused.title)
        assertEquals(Action.Resume, paused.action)
        assertEquals("Paused", present(PipelinePhase.Paused, null).title)
        assertEquals("Captions are off", present(PipelinePhase.Idle, null).title)
    }

    @Test
    fun `a call or another app over sounds-only says sound alerts are paused and offers no tap`() = Localization.withLanguage(UILanguage.English) {
        val call = present(PipelinePhase.Paused, null, interruptedBySystem = true, soundsOnly = true)
        assertEquals("Sound alerts paused for a call or another app", call.title)
        assertEquals("They’ll continue on their own once the microphone is free", call.detail)
        assertEquals(Action.None, call.action)
    }

    @Test
    fun `the phone talking over sounds-only still says so`() = Localization.withLanguage(UILanguage.English) {
        assertEquals("The phone is talking", present(PipelinePhase.Paused, null, pausedForSpeech = true, soundsOnly = true).title)
    }

    @Test
    fun `beside the status button the state line leaves out the tap hint the button already says`() = Localization.withLanguage(UILanguage.English) {
        val listening = present(PipelinePhase.Listening, TranscriptionEngineKind.WhisperKit)
        val paused = present(PipelinePhase.Paused, TranscriptionEngineKind.WhisperKit)
        val off = present(PipelinePhase.Idle, TranscriptionEngineKind.WhisperKit)
        val soundsOnly = present(PipelinePhase.Idle, null, soundsOnly = true)
        for (shown in listOf(listening, paused, off, soundsOnly)) {
            assertTrue(shown.detail?.startsWith("Tap to") == true, "${shown.detail}")
            assertEquals(null, shown.stateDetail, "${shown.detail}")
        }
        val covering = present(
            PipelinePhase.Listening, TranscriptionEngineKind.WhisperKit,
            coveringForCloud = true, coveredEngine = TranscriptionEngineKind.HomeServer, coverReason = EngineUnavailability.Kind.HomeServerUnreachable,
        )
        assertEquals("Can’t reach the home computer, so the phone carries on by itself · Tap to pause", covering.detail)
        assertEquals("Can’t reach the home computer, so the phone carries on by itself", covering.stateDetail)
        val settings = present(failure(unavailable(EngineUnavailability.Kind.CloudLanguageNotCovered)), TranscriptionEngineKind.Cloud)
        assertEquals(settings.detail, settings.stateDetail)
    }

    @Test
    fun `the home computer covering for the cloud says so, not that the phone carries on`() {
        val shown = present(
            PipelinePhase.Listening, TranscriptionEngineKind.HomeServer,
            coveringForCloud = true, coveredEngine = TranscriptionEngineKind.Cloud, coverReason = EngineUnavailability.Kind.NoInternet,
        )
        assertEquals("אין חיבור לענן, ממשיכים עם המחשב בבית · הקישו כדי להשהות", shown.detail)
        assertEquals(Action.Pause, shown.action)
    }

    @Test
    fun `no saved address, a refused key and a slow cloud each say what is wrong, on the screen and in the cover line`() {
        fun shown(why: EngineUnavailability, engine: TranscriptionEngineKind) = present(failure(why), engine)
        fun covering(reason: EngineUnavailability.Kind, detail: String, covered: TranscriptionEngineKind) = present(
            PipelinePhase.Listening, TranscriptionEngineKind.WhisperKit,
            coveringForCloud = true, coveredEngine = covered, coverReason = reason, coverDetail = detail,
        )
        val home = TranscriptionEngineKind.HomeServer
        val noAddressDetail = "no valid server address"
        val noAddress = EngineUnavailability(EngineUnavailability.Kind.HomeServerUnreachable, noAddressDetail)
        assertEquals(HomeServer.rejectionTitle(noAddressDetail), shown(noAddress, home).title)
        assertEquals(Action.OpenEngineSettings, shown(noAddress, home).action)
        val unreachable = EngineUnavailability.Kind.HomeServerUnreachable
        assertEquals(HomeServer.addressCoverDetail(noAddressDetail), covering(unreachable, noAddressDetail, home).detail)
        assertEquals(HomeServer.addressCoverDetail(HomeServer.NEEDS_ENCRYPTION), covering(unreachable, HomeServer.NEEDS_ENCRYPTION, home).detail)
        assertNotEquals(HomeServer.addressCoverDetail(noAddressDetail), covering(unreachable, "no answer", home).detail)
        val cloud = TranscriptionEngineKind.Cloud
        val rejected = CloudSpeechError.KeyRejected.unavailability
        val missing = CloudSpeechError.KeyMissing.unavailability
        assertEquals(CloudKeyCheck.Rejected.message, shown(rejected, cloud).title)
        assertNotEquals(CloudKeyCheck.Rejected.message, shown(missing, cloud).title)
        val keyNeeded = EngineUnavailability.Kind.CloudKeyNeeded
        assertTrue(covering(keyNeeded, rejected.detail, cloud).detail!!.startsWith(CloudKeyCheck.Rejected.message))
        assertFalse(covering(keyNeeded, missing.detail, cloud).detail!!.startsWith(CloudKeyCheck.Rejected.message))
        val slow = shown(CloudSpeechError.TimedOut.unavailability, cloud)
        assertEquals(shown(CloudSpeechError.RateLimited.unavailability, cloud).title, slow.title)
        assertNotEquals(shown(CloudSpeechError.Offline.unavailability, cloud).title, slow.title)
        assertEquals(Action.Retry, slow.action)
        Localization.withLanguage(UILanguage.English) {
            val blocked = shown(CloudSpeechError.SecureLinkFailed.unavailability, cloud)
            assertEquals("Can’t make a secure connection", blocked.title)
            assertNotEquals(shown(CloudSpeechError.Offline.unavailability, cloud).title, blocked.title)
            assertEquals(Action.Retry, blocked.action)
        }
    }

    @Test
    fun pausedForARecordingSaysSoAndOffersNoTap() {
        Localization.withLanguage(UILanguage.English) {
            val shown = present(PipelinePhase.Paused, TranscriptionEngineKind.WhisperKit, pausedForRecording = true)
            assertEquals("Captions are paused while a recording is turned into text", shown.title)
            assertEquals(PhasePresentation.Action.None, shown.action)
            assertEquals("Paused", present(PipelinePhase.Paused, TranscriptionEngineKind.WhisperKit).title)
        }
    }

    @Test
    fun pausedForARecordingWhileSoundsKeepListeningSaysOnlyCaptionsAreOffAndOffersNoTap() {
        Localization.withLanguage(UILanguage.English) {
            val shown = present(PipelinePhase.Paused, TranscriptionEngineKind.WhisperKit, pausedForRecording = true, soundsOnly = true)
            assertEquals("Captions are paused while a recording is turned into text", shown.title)
            assertEquals(PhasePresentation.Action.None, shown.action)
            assertEquals("Listening for sounds only", present(PipelinePhase.Paused, TranscriptionEngineKind.WhisperKit, soundsOnly = true).title)
        }
    }

    @Test
    fun aStartStoppedForARecordingSaysCaptionsAreWaitingNotThatTheyAreOff() {
        Localization.withLanguage(UILanguage.English) {
            val shown = present(PipelinePhase.Idle, TranscriptionEngineKind.WhisperKit, pausedForRecording = true, soundsOnly = true)
            assertEquals("Captions are paused while a recording is turned into text", shown.title)
            assertEquals(PhasePresentation.Action.None, shown.action)
            assertEquals("Captions are off", present(PipelinePhase.Idle, TranscriptionEngineKind.WhisperKit).title)
        }
    }

    @Test
    fun aStartStoppedForARecordingWithSoundsThatCannotListenSaysSoundAlertsArePausedToo() {
        Localization.withLanguage(UILanguage.English) {
            val shown = present(PipelinePhase.Idle, TranscriptionEngineKind.WhisperKit, pausedForRecording = true, soundAlertsPaused = true)
            assertEquals("Captions and sound alerts are paused while a recording is turned into text", shown.title)
        }
    }

    @Test
    fun soundAlertsCountAsPausedForARecordingOnlyWhenNothingListensForSounds() {
        assertEquals(true, PhasePresentation.soundAlertsPausedForRecording(alertsOn = true, listeningForSounds = false))
        assertEquals(false, PhasePresentation.soundAlertsPausedForRecording(alertsOn = true, listeningForSounds = true))
        assertEquals(false, PhasePresentation.soundAlertsPausedForRecording(alertsOn = false, listeningForSounds = false))
    }

    @Test
    fun pausedForARecordingWithSoundAlertsOnSaysTheyArePausedToo() {
        Localization.withLanguage(UILanguage.English) {
            val shown = present(PipelinePhase.Paused, TranscriptionEngineKind.WhisperKit, pausedForRecording = true, soundAlertsPaused = true)
            assertEquals("Captions and sound alerts are paused while a recording is turned into text", shown.title)
            assertEquals("They come back when it’s done", shown.detail)
            assertEquals(PhasePresentation.Action.None, shown.action)
        }
    }

    @Test
    fun soundAlertsPausedChangesNothingOutsideARecordingPause() {
        Localization.withLanguage(UILanguage.English) {
            assertEquals("Paused", present(PipelinePhase.Paused, TranscriptionEngineKind.WhisperKit, soundAlertsPaused = true).title)
        }
    }

    /**
     * The night notification shows this title: someone asleep trusts it for
     * a smoke alarm, so it says "listening" only while something listens.
     */
    @Test
    fun `sounds-only never says it listens while nothing does`() = Localization.withLanguage(UILanguage.English) {
        for (phase in listOf(PipelinePhase.Idle, PipelinePhase.Paused)) {
            val action = if (phase == PipelinePhase.Idle) Action.Start else Action.Resume
            val reopening = present(phase, null, soundsOnly = true, soundsOnlyStartingAgain = true)
            assertEquals("Sound alerts are starting again", reopening.title)
            assertEquals(PhaseTint.Attention, reopening.tint)
            assertEquals(action, reopening.action)
            val deaf = present(phase, null, soundsOnly = true, soundAlertsNotWorking = true)
            assertEquals("Sound alerts aren’t working", deaf.title)
            assertEquals(PhaseTint.Attention, deaf.tint)
            assertEquals(action, deaf.action)
        }
    }

    @Test
    fun `a call, a recording and the phone talking keep their own words while sounds alone are not heard`() = Localization.withLanguage(UILanguage.English) {
        fun shown(interrupted: Boolean = false, recording: Boolean = false, speech: Boolean = false) = present(
            PipelinePhase.Paused, null, interruptedBySystem = interrupted, pausedForSpeech = speech, pausedForRecording = recording,
            soundsOnly = true, soundAlertsNotWorking = true, soundsOnlyStartingAgain = true,
        ).title
        assertEquals("Sound alerts paused for a call or another app", shown(interrupted = true))
        assertEquals("Captions are paused while a recording is turned into text", shown(recording = true))
        assertEquals("The phone is talking", shown(speech = true))
    }

    @Test
    fun `trouble with sound alerts does not change what running or stopped captions say`() = Localization.withLanguage(UILanguage.English) {
        for (phase in listOf(PipelinePhase.Listening, PipelinePhase.Paused, PipelinePhase.Idle)) {
            val usual = present(phase, TranscriptionEngineKind.WhisperKit)
            val troubled = present(phase, TranscriptionEngineKind.WhisperKit, soundAlertsNotWorking = true, soundsOnlyStartingAgain = true)
            assertEquals(listOf(usual.title, usual.detail, usual.tint, usual.action), listOf(troubled.title, troubled.detail, troubled.tint, troubled.action))
        }
    }
}
