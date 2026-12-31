package com.arbelonson.ozen.core

import java.io.File
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

class CallLineSharedCasesTest {
    private val table: JsonObject =
        Json.parseToJsonElement(File(System.getProperty("ozen.fixtures"), "logic/call-line.json").readText(Charsets.UTF_8)).jsonObject

    private fun list(key: String): List<JsonObject> = table.getValue(key).jsonArray.map { it.jsonObject }

    private fun JsonElement?.text(): String? = this?.jsonPrimitive?.contentOrNull

    private fun JsonElement?.texts(): List<String> = this!!.jsonArray.map { it.jsonPrimitive.content }

    private fun said(message: CallMessage?): String? = when (message) {
        null -> null
        is CallMessage.Ready -> listOfNotNull("ready", message.path).joinToString(" ")
        is CallMessage.Refused -> "error ${message.code}"
        is CallMessage.Link -> "link ${message.path}"
        is CallMessage.Ringing -> message.call.let { "ringing ${it.id} ${it.source.rawValue} name=${it.name}" + (it.from?.let { from -> " from=$from" } ?: "") }
        is CallMessage.Connected -> "connected ${message.id}"
        is CallMessage.Ending -> "ending ${message.id}"
        is CallMessage.Ended -> "ended ${message.id} ${message.reason.rawValue}"
        CallMessage.Alive -> "alive"
        is CallMessage.Reach -> "reach line=${message.reach.line} push=${message.reach.push}"
    }

    private fun said(phase: CallPhase): String = when (phase) {
        CallPhase.Idle -> "idle"
        is CallPhase.Ringing -> "ringing ${phase.call.id}"
        is CallPhase.Connecting -> "connecting ${phase.call.id}"
        is CallPhase.Connected -> "connected ${phase.call.id}"
        is CallPhase.Ended -> "ended ${phase.call.id} ${phase.reason.rawValue}"
    }

    private fun fields(frame: String): JsonObject = Json.parseToJsonElement(frame).jsonObject

    @Test
    fun `messages from the computer are read the same`() {
        for (item in list("messages")) {
            assertEquals(item["expect"].text(), said(CallMessage.parse(item["frame"].text()!!)), item["note"].text())
        }
    }

    @Test
    fun `names and numbers are cleaned the same`() {
        for (pair in table.getValue("names").jsonArray.map { it.texts() }) assertEquals(pair[1], CallMessage.plain(pair[0]), "$pair")
        for (pair in table.getValue("numbers").jsonArray.map { it.jsonArray }) assertEquals(pair[1].text(), CallMessage.phoneNumber(pair[0].text()), "$pair")
    }

    @Test
    fun `only an address a browser can use gives a link`() {
        val path = table["path"].text()!!
        for (item in list("links")) {
            assertEquals(item["link"].text(), CallLink.url(item["address"].text()!!, item["pin"].text(), path), item["address"].text())
        }
    }

    @Test
    fun `what the phone types and hears is sent whole`() {
        for (item in list("say")) {
            val sent = CallMessage.say("a", item["text"].text()!!).map(::fields)
            assertEquals(item["parts"].texts(), sent.map { it["text"].text() })
            for (frame in sent) assertEquals(listOf("say", "a"), listOf(frame["type"].text(), frame["id"].text()))
        }
        for (item in list("heard")) {
            val sent = fields(CallMessage.heard("a", item["text"].text()!!))
            assertEquals(listOf("heard", item["sent"].text()), listOf(sent["type"].text(), sent["text"].text()))
        }
    }

    @Test
    fun `sound is read and cut into frames the same`() {
        for (item in list("sound")) {
            val data = item["hex"].text()!!.chunked(2).map { it.toInt(16).toByte() }.toByteArray()
            val expected = item["samples"]?.takeIf { it !is kotlinx.serialization.json.JsonNull }?.jsonArray?.map { it.jsonPrimitive.int / 32_768f }
            assertEquals(expected, CallPCM.samples(data)?.toList(), item["hex"].text())
        }
        assertEquals(16_000, assertNotNull(CallPCM.samples(ByteArray(32_000))).size)
        assertNull(CallPCM.samples(ByteArray(32_002)))
        for (item in list("frames")) {
            var waiting = FloatArray(0)
            val frames = mutableListOf<Int>()
            for (count in item.getValue("chunks").jsonArray.map { it.jsonPrimitive.int }) {
                val (ready, left) = CallPCM.frames(waiting + FloatArray(count) { 0.5f })
                waiting = left
                frames += ready.map { it.size / 2 }
            }
            assertContentEquals(item.getValue("frames").jsonArray.map { it.jsonPrimitive.int }, frames, "$item")
        }
    }

    @Test
    fun `everything that can happen to a call ends the same`() {
        for (item in list("calls")) {
            val machine = CallLineMachine()
            item.getValue("steps").jsonArray.map { it.jsonObject }.forEachIndexed { index, step ->
                val place = "${item["name"].text()}, step ${index + 1}"
                val sent = take(step, machine).map(::fields).map { "${it["type"].text()} ${it["id"].text()}" }
                assertEquals(step["phases"].texts(), machine.takeChanges().map(::said), place)
                assertEquals(step["send"].texts(), sent, place)
                step["quiet"]?.let { assertEquals(it.jsonPrimitive.boolean, machine.isQuiet, place) }
                val died = machine.takeLineDied()
                step["line_died"]?.let { assertEquals(it.jsonPrimitive.boolean, died, place) }
                step["ends_soon"]?.let { assertEquals(it.jsonPrimitive.boolean, machine.endsSoon, place) }
            }
        }
    }

    private fun take(step: JsonObject, machine: CallLineMachine): List<String> {
        step["computer"]?.let { frame ->
            val message = assertNotNull(CallMessage.parse(frame.toString()))
            return machine.received(message, step["may_ring"]?.jsonPrimitive?.boolean ?: true, 1_000.0)
        }
        step["announced"]?.jsonObject?.let { call ->
            machine.announced(IncomingCall(call["id"].text()!!, source = CallSource.Line, from = call["from"].text()), step["may_ring"]?.jsonPrimitive?.boolean ?: true)
            return emptyList()
        }
        step["seconds"]?.jsonPrimitive?.int?.let { seconds -> return (1..seconds).flatMap { machine.secondPassed() } }
        when (val act = step["do"].text()) {
            "answer" -> return machine.answer()
            "decline" -> return machine.decline()
            "hang_up" -> return machine.hangUp()
            "clear" -> machine.clearEnded()
            "line_up" -> machine.lineUp()
            "line_lost" -> machine.lineLost()
            "line_lost_for_good" -> machine.lineLost(forGood = true)
            "sound" -> machine.soundArrived()
            else -> error("an unknown step $act")
        }
        return emptyList()
    }
}
