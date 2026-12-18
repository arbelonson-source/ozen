package com.arbelonson.ozen.core

import java.io.File
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class WhisperModelCatalogSharedCasesTest {
    private fun text(element: JsonElement?): String? = if (element == null || element is JsonNull) null else element.jsonPrimitive.content

    private fun manifestResult(raw: String): String = try {
        val manifest = ReleaseModelManifest.parse(raw.toByteArray(Charsets.UTF_8))
        "ok:${manifest.totalBytes}:${manifest.files.joinToString("|") { it.path }}"
    } catch (failure: ReleaseModelManifest.ParseFailure) {
        when (failure) {
            is ReleaseModelManifest.ParseFailure.NotJSON -> "error:notJSON"
            is ReleaseModelManifest.ParseFailure.NoFiles -> "error:noFiles"
            is ReleaseModelManifest.ParseFailure.BadPath -> "error:badPath:" + failure.path
            is ReleaseModelManifest.ParseFailure.BadSize -> "error:badSize:" + failure.path
            is ReleaseModelManifest.ParseFailure.BadChecksum -> "error:badChecksum:" + failure.path
            is ReleaseModelManifest.ParseFailure.Duplicate -> "error:duplicate:" + failure.name
        }
    }

    private fun manifestExpected(expected: JsonObject): String =
        expected["error"]?.let { "error:" + it.jsonPrimitive.content }
            ?: expected.getValue("ok").jsonObject.let { ok ->
                "ok:${ok.getValue("totalBytes").jsonPrimitive.long}:${ok.getValue("paths").jsonArray.joinToString("|") { it.jsonPrimitive.content }}"
            }

    @Test
    fun `every case in the shared table gives the same answer on this platform`() {
        val file = File(System.getProperty("ozen.fixtures"), "logic/whisper-model-catalog.json")
        val cases = Json.parseToJsonElement(file.readText(Charsets.UTF_8)).jsonObject.getValue("cases").jsonArray
        val failures = mutableListOf<String>()
        fun check(label: String, expected: Any?, actual: Any?) {
            if (expected != actual) failures += "$label: table $expected, Kotlin $actual"
        }
        for (element in cases) {
            val item = element.jsonObject
            val kind = item.getValue("kind").jsonPrimitive.content
            val input = text(item["input"]) ?: ""
            val label = "$kind $input"
            val android = item["android"]?.jsonObject
            val expected: JsonElement = item.getValue("expected")
            val language = UILanguage.fromRawValue(input)
            when (kind) {
                "option" -> {
                    val wanted = JsonObject(expected.jsonObject + (android ?: JsonObject(emptyMap())))
                    val option = WhisperModelCatalog.option(input)
                    if (option == null) { failures += "$label: missing"; continue }
                    val source = option.source
                    check("$label name", text(wanted["name"]), option.displayName)
                    check("$label sizeMB", wanted.getValue("sizeMB").jsonPrimitive.int, option.sizeMB)
                    check("$label install", wanted.getValue("installMegabytes").jsonPrimitive.int, option.installMegabytes)
                    check("$label quality", wanted.getValue("hebrewQuality").jsonPrimitive.int, option.hebrewQuality)
                    check("$label speed", wanted.getValue("speed").jsonPrimitive.int, option.speed)
                    check("$label note", text(wanted["note"]), option.note)
                    check("$label recommended", wanted.getValue("isRecommended").jsonPrimitive.boolean, option.isRecommended)
                    check("$label hebrew only", wanted.getValue("isHebrewOnly").jsonPrimitive.boolean, option.isHebrewOnly)
                    check("$label tag", text(wanted["releaseTag"]), (source as? WhisperModelSource.OzenRelease)?.tag)
                    check("$label folder", text(wanted["folderName"]), option.folderName)
                }
                "listed" -> check(label, expected.jsonArray.map { it.jsonPrimitive.content }, WhisperModelCatalog.listed(language!!).map { it.variant })
                "recommended" -> check(label, text(expected), WhisperModelCatalog.recommendedVariant(language!!))
                "writes" -> expected.jsonObject.forEach { (name, value) ->
                    check("$label $name", value.jsonPrimitive.boolean, PhoneModelLanguage.writes(input, UILanguage.fromRawValue(name)!!))
                }
                "modelNote" -> {
                    val variant = text(item["variant"])!!
                    for (name in listOf("english", "hebrew")) {
                        val actual = Localization.withLanguage(UILanguage.fromRawValue(name)!!) { PhoneModelLanguage.note(variant, language!!) }
                        check("$label $variant in $name", text((expected as? JsonObject)?.get(name)), actual)
                    }
                }
                "keepModelTitle" -> {
                    val variant = text(item["variant"])!!
                    expected.jsonObject.forEach { (name, value) ->
                        val actual = Localization.withLanguage(UILanguage.fromRawValue(name)!!) { PhoneModelLanguage.keepModelTitle(variant, language!!) }
                        check("$label $variant in $name", value.jsonPrimitive.content, actual)
                    }
                }
                "anyModelWrites" -> check(label, expected.jsonPrimitive.boolean, PhoneModelLanguage.anyModelWrites(language!!))
                "folderName" -> check(label, text(expected), WhisperModelCatalog.folderName(input))
                "variantFromFolder" -> check(label, text(expected), WhisperModelCatalog.variantFromFolderName(input))
                "improvesHebrew" -> check(label, expected.jsonPrimitive.boolean, WhisperModelCatalog.recommendedImproves(input))
                "improvesOther" -> check("$label ${text(item["variant"])}", expected.jsonPrimitive.boolean, WhisperModelCatalog.recommendedImproves(text(item["variant"])!!, language!!))
                "manifest" -> {
                    val wanted = (android ?: expected).jsonObject
                    check(label, manifestExpected(wanted), manifestResult(input))
                }
                "assetUrl" -> check(
                    label,
                    text(android?.get("expected") ?: expected),
                    ReleaseModelURLs.asset(text(item["repository"])!!, text(item["tag"])!!, input).toASCIIString(),
                )
                "plan" -> {
                    val files = item.getValue("files").jsonArray.map { pair ->
                        ReleaseModelFile(pair.jsonArray[0].jsonPrimitive.content, pair.jsonArray[0].jsonPrimitive.content, pair.jsonArray[1].jsonPrimitive.long, "a".repeat(64))
                    }
                    val disk = item.getValue("disk").jsonObject.mapValues { it.value.jsonPrimitive.long }
                    val steps = ReleaseDownloadPlan.steps(ReleaseModelManifest(files)) { disk[it] }
                    check(
                        "plan ${item["files"]} ${item["disk"]}",
                        expected.jsonArray.map { it.jsonArray[0].jsonPrimitive.content to it.jsonArray[1].jsonPrimitive.long },
                        steps.map { it.file.path to it.resumeFrom },
                    )
                }
                else -> failures += "bad case: $kind"
            }
        }
        assertTrue(cases.size > 250)
        assertEquals(emptyList(), failures, failures.joinToString("\n"))
    }
}
