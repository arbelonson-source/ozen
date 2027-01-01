package com.arbelonson.ozen.core

import java.io.File
import java.util.UUID
import kotlinx.serialization.json.*
import kotlin.test.Test
import kotlin.test.assertEquals

class StarredDatesTest {
    @Test
    fun localMidnight() {
        val file = File(System.getProperty("ozen.fixtures"), "logic/starred-dates.json")
        val start = 1_798_840_740.0
        for (item in Json.parseToJsonElement(file.readText()).jsonArray.map { it.jsonObject }) {
            val session = UUID.randomUUID()
            val lines = item.getValue("seconds").jsonArray.map {
                val seconds = it.jsonPrimitive.double
                val segment = SavedSegment(
                    id = UUID.randomUUID(), text = if (seconds == 0.0) "Before" else "I took it now",
                    speakerName = null, speakerClusterID = null, startTimestamp = start + seconds, isCommitted = true, isStarred = true,
                )
                StarredLine(
                    session, start, segment, utcOffsetSeconds = 7200, timeZoneId = "Asia/Jerusalem",
                    fromRecording = item.getValue("recording").jsonPrimitive.boolean,
                )
            }
            assertEquals(item.getValue("expected").jsonPrimitive.content, TranscriptHistoryStore.exportStarredText(lines))
        }
    }
}
