package com.arbelonson.ozen.core

import java.io.File
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.float
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class SpeakerClustersSharedCasesTest {
    private val table: JsonObject =
        Json.parseToJsonElement(File(System.getProperty("ozen.fixtures"), "logic/speaker-clusters.json").readText(Charsets.UTF_8)).jsonObject

    private fun vector(value: JsonArray) = FloatArray(value.size) { value[it].jsonPrimitive.float }

    private fun stranger(index: Int) = FloatArray(300).also { it[index] = 1f }

    @Test
    fun `the same voices are the same speakers, doubts and numbers as in the shared table`() {
        val cases = table.getValue("cases").jsonArray.map { it.jsonObject }
        val failures = mutableListOf<String>()
        for (item in cases) {
            val note = item.getValue("note").jsonPrimitive.content
            val clusterer = EmbeddingClusterer(item["threshold"]?.jsonPrimitive?.float ?: 0.75f)
            val expect = (item["android"] ?: item.getValue("expect")).jsonObject
            val wanted = expect.getValue("steps").jsonArray.map { it.jsonObject }
            for ((index, op) in item.getValue("ops").jsonArray.map { it.jsonObject }.withIndex()) {
                val step = wanted[index]
                val at = index + 1
                when (op.getValue("op").jsonPrimitive.content) {
                    "assign" -> {
                        val id = clusterer.assign(vector(op.getValue("v").jsonArray))
                        if (id != step.getValue("id").jsonPrimitive.int) failures += "$note: speaker at step $at, table ${step.getValue("id")}, Kotlin $id"
                        if (clusterer.lastWindowDoubtful != (step.getValue("doubtful").jsonPrimitive.int == 1)) failures += "$note: doubtful at step $at, table ${step.getValue("doubtful")}, Kotlin ${clusterer.lastWindowDoubtful}"
                        if (clusterer.lastWindowOpenedByPair != (step.getValue("pair").jsonPrimitive.int == 1)) failures += "$note: pair at step $at, table ${step.getValue("pair")}, Kotlin ${clusterer.lastWindowOpenedByPair}"
                        if (clusterer.lastWindowOpened != (step.getValue("opened").jsonPrimitive.int == 1)) failures += "$note: opened at step $at, table ${step.getValue("opened")}, Kotlin ${clusterer.lastWindowOpened}"
                    }
                    "enroll" -> {
                        val id = clusterer.enroll(op.getValue("name").jsonPrimitive.content, vector(op.getValue("v").jsonArray))
                        if (id != step.getValue("id").jsonPrimitive.int) failures += "$note: enrolled speaker at step $at, table ${step.getValue("id")}, Kotlin $id"
                    }
                    "name" -> clusterer.nameCluster(op.getValue("id").jsonPrimitive.int, op.getValue("name").jsonPrimitive.content)
                    "forgetName" -> clusterer.forgetName(op.getValue("name").jsonPrimitive.content)
                    "strangers" -> repeat(op.getValue("count").jsonPrimitive.int) { clusterer.assign(stranger(it)) }
                    "conversations" -> repeat(op.getValue("count").jsonPrimitive.int) {
                        clusterer.assign(stranger(it))
                        clusterer.startNewConversation()
                    }
                    "linesCleared" -> {
                        clusterer.startNewConversation()
                        clusterer.linesCleared()
                    }
                    "newConversation" -> clusterer.startNewConversation()
                    else -> failures += "$note: no such op ${op["op"]}"
                }
            }
            val names = clusterer.displayNames()
            for (want in expect["labels"]?.jsonArray.orEmpty().map { it.jsonObject }) {
                val id = want.getValue("id").jsonPrimitive.int
                val shown = want.getValue("label").jsonPrimitive
                val label = when {
                    shown is JsonNull -> EmbeddingClusterer.unknownSpeakerName
                    shown.isString -> shown.content
                    else -> EmbeddingClusterer.genericName(shown.int)
                }
                if (clusterer.displayName(id) != label) failures += "$note: label of speaker $id, table $label, Kotlin ${clusterer.displayName(id)}"
                if (names(id) != label) failures += "$note: saved label of speaker $id, table $label, Kotlin ${names(id)}"
            }
            val left = (expect.getValue("clusters") as? JsonArray ?: continue).map { it.jsonObject }
            if (clusterer.clusters.size != left.size) failures += "$note: speakers left, table ${left.size}, Kotlin ${clusterer.clusters.size}"
            for ((cluster, want) in clusterer.clusters.zip(left)) {
                if (cluster.id != want.getValue("id").jsonPrimitive.int) failures += "$note: id, table ${want.getValue("id")}, Kotlin ${cluster.id}"
                if (cluster.number != want.getValue("number").jsonPrimitive.int) failures += "$note: number of speaker ${cluster.id}, table ${want.getValue("number")}, Kotlin ${cluster.number}"
                if (cluster.sampleCount != want.getValue("samples").jsonPrimitive.int) failures += "$note: windows of speaker ${cluster.id}, table ${want.getValue("samples")}, Kotlin ${cluster.sampleCount}"
                val name = want.getValue("name").let { if (it is JsonNull) null else it.jsonPrimitive.content }
                if (cluster.name != name) failures += "$note: name of speaker ${cluster.id}, table $name, Kotlin ${cluster.name}"
            }
        }
        assertTrue(cases.size >= 39)
        assertEquals(emptyList(), failures, failures.joinToString("\n"))
    }
}
