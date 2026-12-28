package com.arbelonson.ozen

import java.io.File
import java.util.UUID
import java.util.concurrent.TimeUnit
import kotlin.test.Test
import kotlin.test.assertEquals

object SavedScreenHashes {
    @JvmStatic
    fun main(args: Array<String>) {
        repeat(args.first().toInt()) { System.identityHashCode(Any()) }
        val line = UUID(1, 2) to UUID(3, 4)
        val hashes = Front.entries.map { FrontScreen(it).savedUnder.hashCode() } +
            FrontScreen(Front.Conversation, line).savedUnder.hashCode()
        println("hashes " + hashes.joinToString(","))
    }
}

class ScreensSurviveProcessDeathTest {
    private fun hashesInANewProcess(identityHashesBefore: Int): List<String> {
        val process = ProcessBuilder(
            File(System.getProperty("java.home"), "bin/java").path, "-cp", System.getProperty("java.class.path"),
            SavedScreenHashes::class.java.name, "$identityHashesBefore",
        ).redirectErrorStream(true).start()
        val printed = process.inputStream.bufferedReader().readText()
        check(process.waitFor(60, TimeUnit.SECONDS)) { "still running" }
        return printed.lines().firstOrNull { it.startsWith("hashes ") }?.removePrefix("hashes ")?.split(",") ?: error(printed)
    }

    @Test
    fun `what a screen keeps is found again under the same key after Android ends the app`() {
        val first = hashesInANewProcess(1)
        assertEquals(Front.entries.size + 1, first.size)
        assertEquals(first, hashesInANewProcess(7))
        assertEquals(first.size, first.toSet().size)
    }
}
