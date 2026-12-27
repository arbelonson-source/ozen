package com.arbelonson.ozen.core

import java.io.File
import java.nio.file.Files
import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue

class TornConversationFileTest {
    private val id = UUID.fromString("BBBBBBBB-0000-4000-8000-000000000031")
    private val first = """{"id":"AAAAAAAA-0000-4000-8000-000000000001","text":"first","startTimestamp":1,"isCommitted":true}"""
    private val second = """{"id":"AAAAAAAA-0000-4000-8000-000000000002","text":"second","startTimestamp":2,"isCommitted":true}"""
    private val head = """{"id":"$id","startedAt":1000,"engine":"whisperKit","segments":["""

    private fun <T> withStore(file: ByteArray, block: (TranscriptHistoryStore, File) -> T): T {
        val dir = Files.createTempDirectory("ozen-torn").toFile()
        try {
            File(dir, "${id.toString().uppercase()}.json").writeBytes(file)
            return block(TranscriptHistoryStore(dir), dir)
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun `a cut in the middle of a multi-byte character keeps the lines before it`() {
        val bytes = "$head$first,$second,{\"id\":\"AAAAAAAA-0000-4000-8000-000000000003\",\"text\":\"".toByteArray() + "👍".toByteArray().copyOf(2)
        withStore(bytes) { store, _ ->
            assertEquals(listOf("first", "second"), store.load(id)?.segments?.map { it.text })
            assertEquals(1, store.listSummaries().size)
        }
    }

    @Test
    fun `starring a line of a cut-off file keeps the whole lines and writes a complete file`() {
        withStore("$head$first,$second,{\"id\":\"AAAAAA".toByteArray()) { store, dir ->
            val line = UUID.fromString("AAAAAAAA-0000-4000-8000-000000000002")
            assertEquals(true, store.toggleStar(line, id, true))
            val record = TranscriptSessionRecord.fromJson(File(dir, "${id.toString().uppercase()}.json").readText())
            assertEquals(listOf("first", "second"), record.segments.map { it.text })
            assertEquals(listOf("second"), record.segments.filter { it.isStarred }.map { it.text })
        }
    }

    @Test
    fun `a file that is whole but not a conversation is not recovered`() {
        withStore("""{"startedAt":1000,"segments":[$first]}""".toByteArray()) { store, _ ->
            assertNull(store.load(id))
            assertTrue(store.listSummaries().isEmpty())
        }
    }

    @Test
    fun `a file with no whole line yet recovers nothing`() {
        assertNull(TornConversationFile.recovered("$head{\"id\":\"AAAA".toByteArray()))
        assertNull(TornConversationFile.recovered("[1,2".toByteArray()))
        assertNull(TornConversationFile.recovered(ByteArray(0)))
    }

    @Test
    fun `brackets and quotes inside a line's text do not move the cut`() {
        val tricky = """{"id":"AAAAAAAA-0000-4000-8000-000000000009","text":"a } ] , \" { [ b","startTimestamp":1,"isCommitted":true}"""
        withStore("$head$tricky,{\"id\":\"AAAA".toByteArray()) { store, _ ->
            assertEquals(listOf("a } ] , \" { [ b"), store.load(id)?.segments?.map { it.text })
        }
    }
}
