package com.arbelonson.ozen.core

import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

class ScreenAwakeSharedCasesTest {
    private val table: JsonObject =
        Json.parseToJsonElement(File(System.getProperty("ozen.fixtures"), "logic/screen-awake.json").readText(Charsets.UTF_8)).jsonObject

    private fun phase(name: String): PipelinePhase = when (name) {
        "listening" -> PipelinePhase.Listening
        "idle" -> PipelinePhase.Idle
        "paused" -> PipelinePhase.Paused
        "failed" -> PipelinePhase.Failed(PipelineFailure(kind = PipelineFailure.Kind.AudioSessionFailed, detail = ""))
        "preparing" -> PipelinePhase.PreparingEngine(EnginePreparationProgress(stage = EnginePreparationProgress.Stage.LoadingModel))
        else -> error("unknown phase $name")
    }

    @Test
    fun `every row keeps the screen on or lets it lock the same on this platform`() {
        assertEquals(table.getValue("quietLockSeconds").jsonPrimitive.double, ScreenAwakePolicy.quietLockSeconds)
        val rows = table.getValue("cases").jsonArray.map { it.jsonObject }
        assertTrue(rows.size >= 13)
        val failures = rows.mapNotNull { row ->
            val now = 100_000.0
            val awake = ScreenAwakePolicy.shouldKeepAwake(
                phase(row.getValue("phase").jsonPrimitive.content),
                keepAwakeWhileListening = row.getValue("switchOn").jsonPrimitive.boolean,
                lastActivityAt = row.getValue("quietSeconds").jsonPrimitive.doubleOrNull?.let { now - it },
                now = now,
                isOnCharger = row.getValue("onCharger").jsonPrimitive.boolean,
            )
            row.getValue("note").jsonPrimitive.content.takeIf { awake != row.getValue("awake").jsonPrimitive.boolean }
        }
        assertEquals(emptyList(), failures)
    }
}
