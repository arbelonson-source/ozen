package com.arbelonson.ozen

import android.app.Notification
import android.app.PendingIntent
import android.content.Intent
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.LockScreenCaptionContent
import com.arbelonson.ozen.core.LockScreenCaptionLine
import com.arbelonson.ozen.core.tr
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ListeningNotificationDeviceTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext

    private fun Notification.text(key: String) = extras.getCharSequence(key)?.toString()

    @Test
    fun theLockScreenShowsTheNewestLineWithItsSpeakerBothLinesOpenedAndHowLongAgo() {
        val content = LockScreenCaptionContent(
            lines = listOf(
                LockScreenCaptionLine(speaker = "Dana", text = "How did you sleep", isFinal = true),
                LockScreenCaptionLine(speaker = null, text = "Fine thanks", isFinal = true, sameSpeakerAsAbove = true),
            ),
            status = "Listening",
            ageNote = "said 2 minutes ago",
        )
        val shown = ListeningService.notification(context, content, public = true)
        assertEquals("Listening", shown.text(Notification.EXTRA_TITLE))
        assertEquals("Dana: Fine thanks", shown.text(Notification.EXTRA_TEXT))
        assertEquals("Dana: How did you sleep\nFine thanks", shown.text(Notification.EXTRA_BIG_TEXT))
        assertEquals("said 2 minutes ago", shown.text(Notification.EXTRA_SUB_TEXT))
        assertEquals(Notification.VISIBILITY_PUBLIC, shown.visibility)
    }

    // Closed, the notification is one row: it ends with the newest words
    // and fits this phone's row, and opened the line is whole.
    @Test
    fun aSingleLongLineOnTheLockScreenShowsItsNewestWordsClosedAndOpensToTheWholeLine() {
        val said = "The doctor said to take the new pills twice a day with food and to come back next Tuesday"
        val content = LockScreenCaptionContent(
            lines = listOf(LockScreenCaptionLine(speaker = "Dana", text = said, isFinal = true)),
            status = "Listening",
        )
        val screen = context.resources.configuration
        val row = ListeningNotice.rowCharacters(minOf(screen.screenWidthDp, screen.screenHeightDp), screen.fontScale)
        val shown = ListeningService.notification(context, content, public = true)
        val closed = shown.text(Notification.EXTRA_TEXT).orEmpty()
        val words = closed.removePrefix("Dana: ").removePrefix("…")
        assertTrue(closed, closed.contains("…") && words.endsWith("Tuesday") && said.endsWith(words))
        assertTrue(closed, closed.length <= row)
        assertEquals("Dana: $said", shown.text(Notification.EXTRA_BIG_TEXT))
    }

    @Test
    fun withCaptionsKeptOffTheLockScreenTheLockedPhoneShowsOnlyTheStatus() {
        val content = LockScreenCaptionContent(
            lines = listOf(
                LockScreenCaptionLine(speaker = "Dana", text = "See you at dinner", isFinal = true),
                LockScreenCaptionLine(speaker = null, text = "Bring the cake", isFinal = true),
            ),
            status = "Listening",
            ageNote = "said 2 minutes ago",
        )
        val shown = ListeningService.notification(context, content, public = false)
        assertEquals("Listening", shown.text(Notification.EXTRA_TITLE))
        val everything = listOfNotNull(shown, shown.publicVersion).flatMap { notification ->
            notification.extras.keySet().mapNotNull { key -> notification.extras.get(key)?.toString() }
        }
        assertEquals(emptyList<String>(), everything.filter { "dinner" in it || "cake" in it || "minutes ago" in it })
        assertNull(shown.text(Notification.EXTRA_TEXT))
        assertNull(shown.text(Notification.EXTRA_SUB_TEXT))
    }

    private fun assertCarriesOnlyTheStopButton(shown: Notification) {
        val actions = shown.actions
        assertEquals(1, actions?.size ?: 0)
        assertEquals(tr("עצירה", "Stop"), actions[0].title.toString())
        val pause = Intent(context, ListeningService::class.java).setAction(ListeningService.ACTION_PAUSE)
        val same = PendingIntent.getService(context, 1, pause, PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE)
        assertNotNull(same)
        assertEquals(same, actions[0].actionIntent)
    }

    @Test
    fun theNotificationHasAStopButtonThatPausesListeningWithAndWithoutLockScreenCaptions() {
        val content = LockScreenCaptionContent(
            lines = listOf(LockScreenCaptionLine(speaker = null, text = "Hello", isFinal = true)),
            status = "Listening",
            ageNote = null,
        )
        assertCarriesOnlyTheStopButton(ListeningService.notification(context, content, public = true))
        assertCarriesOnlyTheStopButton(ListeningService.notification(context, content, public = false))
    }

    @Test
    fun swipingTheNotificationAwayOnAndroid14SendsTheServiceAMessageToPutItBack() {
        val content = LockScreenCaptionContent(lines = emptyList(), status = "Listening", ageNote = null)
        listOf(true, false).forEach { public ->
            val shown = ListeningService.notification(context, content, public = public)
            assertNotNull(shown.deleteIntent)
            val repost = Intent(context, ListeningService::class.java).setAction(ListeningService.ACTION_REPOST)
            val same = PendingIntent.getService(context, 2, repost, PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE)
            assertNotNull(same)
            assertEquals(same, shown.deleteIntent)
        }
    }
}
