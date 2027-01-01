package com.arbelonson.ozen.core

import java.io.File
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class StoppedCaptionsNoticeSharedCasesTest {
    private val table: JsonObject =
        Json.parseToJsonElement(File(System.getProperty("ozen.fixtures"), "logic/stopped-captions-notice.json").readText(Charsets.UTF_8)).jsonObject

    private fun engine(kind: EngineUnavailability.Kind) =
        PipelineFailure(PipelineFailure.Kind.EngineUnavailable, "", EngineUnavailability(kind, ""))

    private fun failure(name: String) = when (name) {
        "noMic" -> PipelineFailure(PipelineFailure.Kind.NoAudioInputs, "none")
        "permission" -> PipelineFailure(PipelineFailure.Kind.MicrophonePermissionDenied, "denied")
        "storage" -> engine(EngineUnavailability.Kind.NotEnoughStorage)
        "waitingForWiFi" -> engine(EngineUnavailability.Kind.WaitingForWiFi)
        "homeServerUnreachable" -> engine(EngineUnavailability.Kind.HomeServerUnreachable)
        else -> PipelineFailure(PipelineFailure.Kind.TranscriptionStopped, "stream ended")
    }

    private fun cause(name: String): StoppedCaptionsNotice.Cause = when (name) {
        "callEnded" -> StoppedCaptionsNotice.Cause.CallEnded
        "otherApp" -> StoppedCaptionsNotice.Cause.OtherAppHasMicrophone
        "otherAppSoundsOnly" -> StoppedCaptionsNotice.Cause.SoundAlertsPausedByAnotherApp
        "callEndedSoundsOnly" -> StoppedCaptionsNotice.Cause.SoundAlertsStoppedAfterCall
        "soundAlertsNotWorking" -> StoppedCaptionsNotice.Cause.SoundAlertsNotWorking
        "silent" -> StoppedCaptionsNotice.Cause.SoundAlertsMicrophoneSilent
        "soundAlertsStopped" -> StoppedCaptionsNotice.Cause.SoundAlertsStopped
        else -> StoppedCaptionsNotice.Cause.Failed(failure(name))
    }

    private fun token(update: StoppedCaptionsNotice.Update?): String = when (update) {
        null -> "none"
        is StoppedCaptionsNotice.Update.Post -> "post:" + update.content.title
        is StoppedCaptionsNotice.Update.Withdraw -> "withdraw"
        is StoppedCaptionsNotice.Update.Schedule -> "schedule(${update.afterSeconds.toInt()}):" + update.content.title
        is StoppedCaptionsNotice.Update.Cancel -> "cancel"
        is StoppedCaptionsNotice.Update.Revise -> "revise:" + update.content.title
        is StoppedCaptionsNotice.Update.Realert -> "realert:" + update.content.title
        is StoppedCaptionsNotice.Update.Replace -> "replace(${token(update.old)},${token(update.new)})"
    }

    private fun JsonObject.flag(name: String) = this[name]?.jsonPrimitive?.boolean ?: false

    private fun JsonObject.text(name: String) = this[name]?.takeIf { it !is JsonNull }?.jsonPrimitive?.content

    @Test
    fun `what stops captions, and the carried address, is the same as in the shared table`() {
        val cases = table.getValue("causes").jsonArray.map { it.jsonObject }
        val failures = mutableListOf<String>()
        for (item in cases) {
            val note = item.getValue("note").jsonPrimitive.content
            val phase = when (item.getValue("phase").jsonPrimitive.content) {
                "idle" -> PipelinePhase.Idle
                "startingAudio" -> PipelinePhase.StartingAudio
                "listening" -> PipelinePhase.Listening
                "paused" -> PipelinePhase.Paused
                else -> PipelinePhase.Failed(failure(item.getValue("failure").jsonPrimitive.content))
            }
            val actual = StoppedCaptionsNotice.cause(
                phase = phase,
                retryScheduled = item.flag("retryScheduled"),
                systemInterrupted = item.flag("interrupted"),
                callEndedDuringInterruption = item.flag("callEnded"),
                soundsOnlyStopped = item.flag("soundsOnlyStopped"),
                interruptedByCall = item.flag("byCall"),
                soundsOnlyChosen = item.flag("soundsOnly"),
                soundAlertsNotWorking = item.flag("soundAlertsNotWorking"),
                homeServerAddress = item.text("address"),
            )
            val wanted = item.text("expect")
            val got = when (actual) {
                null -> null
                is StoppedCaptionsNotice.Cause.Failed -> "failed"
                StoppedCaptionsNotice.Cause.CallEnded -> "callEnded"
                StoppedCaptionsNotice.Cause.OtherAppHasMicrophone -> "otherApp"
                StoppedCaptionsNotice.Cause.SoundAlertsPausedByAnotherApp -> "otherAppSoundsOnly"
                StoppedCaptionsNotice.Cause.SoundAlertsStoppedAfterCall -> "callEndedSoundsOnly"
                StoppedCaptionsNotice.Cause.SoundAlertsNotWorking -> "soundAlertsNotWorking"
                StoppedCaptionsNotice.Cause.SoundAlertsStopped -> "soundAlertsStopped"
                else -> actual.toString()
            }
            if (got != wanted) failures += "$note: table $wanted, Kotlin $got"
            if (actual is StoppedCaptionsNotice.Cause.Failed) {
                if (actual.failure != failure(item.getValue("failure").jsonPrimitive.content)) failures += "$note: failure"
                if (actual.homeServerAddress != item.text("expectAddress")) failures += "$note: address, table ${item.text("expectAddress")}, Kotlin ${actual.homeServerAddress}"
            }
        }
        assertTrue(cases.size >= 30)
        assertEquals(emptyList(), failures, failures.joinToString("\n"))
    }

    @Test
    fun `a stop is posted, revised, scheduled and withdrawn the same way as in the shared table, except where Android differs on purpose`() = Localization.withLanguage(UILanguage.English) {
        val cases = table.getValue("updates").jsonArray.map { it.jsonObject }
        val failures = mutableListOf<String>()
        for (item in cases) {
            val notice = StoppedCaptionsNotice()
            val actual = item.getValue("steps").jsonArray.map { it.jsonObject }.map { step ->
                val name = step.text("cause")
                token(
                    notice.update(
                        cause = name?.let(::cause),
                        appIsActive = step["active"]?.jsonPrimitive?.boolean ?: false,
                        isEnabled = step["enabled"]?.jsonPrimitive?.boolean ?: true,
                        soundAlertsMeantToRun = step["meant"]?.jsonPrimitive?.boolean ?: true,
                        now = step.getValue("now").jsonPrimitive.double,
                    ),
                )
            }
            val wanted = (item["android"] ?: item.getValue("expect")).jsonArray.map { it.jsonPrimitive.content }
            if (actual != wanted) failures += "${item.getValue("note").jsonPrimitive.content}: table $wanted, Kotlin $actual"
        }
        assertTrue(cases.size >= 15)
        assertEquals(emptyList(), failures, failures.joinToString("\n"))
    }

    @Test
    fun `the words of each stop, in English, are the same as in the shared table`() = Localization.withLanguage(UILanguage.English) {
        val cases = table.getValue("content").jsonArray.map { it.jsonObject }
        val failures = mutableListOf<String>()
        for (item in cases) {
            val name = item.getValue("cause").jsonPrimitive.content
            val content = StoppedCaptionsNotice.content(cause(name))
            if (content.title != item.getValue("title").jsonPrimitive.content) failures += "$name: title, table ${item.getValue("title")}, Kotlin ${content.title}"
            val body = item.getValue("body").jsonPrimitive.content
            if (body.isNotEmpty() && content.body != body) failures += "$name: body, table $body, Kotlin ${content.body}"
            if (content.body.isEmpty() || !content.isUrgent || content.identifier != "captions-stopped") failures += "$name: shape"
        }
        assertTrue(cases.size >= 8)
        assertEquals(emptyList(), failures, failures.joinToString("\n"))
    }
}
