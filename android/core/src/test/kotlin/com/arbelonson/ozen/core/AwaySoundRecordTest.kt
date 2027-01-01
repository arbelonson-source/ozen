package com.arbelonson.ozen.core

import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull

class AwaySoundRecordTest {
    @Test fun uncertainBangSurvivesRestart() {
        for (id in listOf("gunshot_gunfire", "artillery_fire")) {
            for (score in listOf(0.6, 0.849, 0.85)) {
                val sound = alert(id, 100.0).copy(confidence = score)
                val back = assertNotNull(AwaySoundRecord.decode(AwaySoundRecord.encode(sound), 101.0))
                val note = assertNotNull(BackgroundAlertPolicy().notification(back, false, 101.0))
                assertEquals(score, back.confidence)
                assertEquals(true, SoundAlertSpeech.spoken(back).contains(note.title))
                if (score < 0.85) assertEquals(true, SoundAlertSpeech.spoken(back).contains(note.body))
                assertEquals(true, note.isUrgent)
                assertEquals(if (score < 0.85) tr("רעש חזק", "Loud bang") else sound.event.name, note.title)
                if (score < 0.85) assertEquals(tr("יכול להיות ירי או פיצוץ", "Could be a shot or an explosion"), note.body)
            }
        }
    }

    private fun alert(identifier: String, at: Double) =
        SoundAlert(event = assertNotNull(SoundEventCatalog.event(identifier)), confidence = 0.9, timestamp = at)

    @Test
    fun `a sound kept while away comes back after the app was ended, with its time and id`() {
        val smoke = alert("smoke_detector", 1_000.0)
        val back = assertNotNull(AwaySoundRecord.decode(AwaySoundRecord.encode(smoke), now = 1_000.0 + 3_600))
        assertEquals(smoke.event, back.event)
        assertEquals(smoke.id, back.id)
        assertEquals(1_000.0, back.timestamp)
    }

    @Test
    fun `a record too old to name its time plainly, from the future, of an unknown sound or garbled is dropped`() {
        val record = AwaySoundRecord.encode(alert("door_bell", 1_000.0))
        val id = UUID.randomUUID()
        assertNull(AwaySoundRecord.decode(record, now = 1_000.0 + AwaySoundRecord.KEPT_SECONDS + 1))
        assertNull(AwaySoundRecord.decode(record, now = 1_000.0 - 301))
        assertNull(AwaySoundRecord.decode("v1\tno_such_sound\t1000.0\t$id", now = 1_000.0))
        assertNull(AwaySoundRecord.decode("v2\tdoor_bell\t1000.0\t$id", now = 1_000.0))
        assertNull(AwaySoundRecord.decode("v1\tdoor_bell\tnot a time\t$id", now = 1_000.0))
        assertNull(AwaySoundRecord.decode("v1\tdoor_bell\t1000.0\tnot an id", now = 1_000.0))
        assertNull(AwaySoundRecord.decode("garbage", now = 1_000.0))
        assertNull(AwaySoundRecord.decode(null, now = 1_000.0))
        assertNotNull(AwaySoundRecord.decode(record, now = 1_000.0 + AwaySoundRecord.KEPT_SECONDS), "twelve hours exactly is still kept")
    }

    @Test
    fun `a kept sound is named in the app's language when it is shown, not when it was restored`() {
        val record = Localization.withLanguage(UILanguage.Hebrew) { AwaySoundRecord.encode(alert("smoke_detector", 1_000.0)) }
        val restored = assertNotNull(Localization.withLanguage(UILanguage.Hebrew) { AwaySoundRecord.decode(record, now = 2_000.0) })
        val shown = Localization.withLanguage(UILanguage.English) { AwaySoundRecord.inCurrentLanguage(restored) }
        assertEquals("Smoke detector", shown.event.name)
        assertEquals(restored.id, shown.id)
        assertEquals(1_000.0, shown.timestamp)
    }
}
