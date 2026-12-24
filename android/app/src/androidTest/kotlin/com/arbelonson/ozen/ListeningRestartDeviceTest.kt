package com.arbelonson.ozen

import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ListeningRestartDeviceTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val app = context.applicationContext as OzenApplication
    private val manager = context.getSystemService(NotificationManager::class.java)
    private val notifyBefore = app.settings.current.value.notifyWhenInBackground
    private val now = 1_800_000_000.0
    private val resumed = ArrayList<Context>()

    private class Store(private var value: String?) : ListeningRecordStore {
        override fun read(): String? = value

        override fun write(value: String) {
            this.value = value
        }

        override fun clear() {
            value = null
        }
    }

    private fun live() = Store(ListeningCut.encode(ListeningCut.Record(now - 7_200, now - 3_600, 1)))

    private fun noticesUp(): Int = manager.activeNotifications.count { it.notification.extras.getString(Notification.EXTRA_TITLE) == ListeningRestart.Notice(now).title() }

    @Before
    fun setUp() {
        app.settings.change { it.notifyWhenInBackground = true }
        manager.cancelAll()
    }

    @After
    fun restore() {
        manager.cancelAll()
        app.settings.change { it.notifyWhenInBackground = notifyBefore }
    }

    @Test
    fun listeningLeftOnBeforeAndroid11IsTakenUpAgainWithoutANotice() {
        ListeningRestart.tell(context, live(), now, sdk = 29) { resumed += it }
        assertEquals(1, resumed.size)
        Thread.sleep(500)
        assertEquals(0, noticesUp())
    }

    @Test
    fun fromAndroid11TheNoticeIsPostedAndNothingStarts() {
        ListeningRestart.tell(context, live(), now, sdk = 30) { resumed += it }
        assertEquals(0, resumed.size)
        waitFor { noticesUp() == 1 }
        assertEquals(1, noticesUp())
    }

    @Test
    fun listeningPausedByHandIsNotTakenUpAgainBeforeAndroid11AndTheNoticeIsPosted() {
        ListeningRestart.tell(context, live(), now, sdk = 29, pausedByHand = { true }) { resumed += it }
        assertEquals(0, resumed.size)
        waitFor { noticesUp() == 1 }
        assertEquals(1, noticesUp())
    }

    @Test
    fun listeningStoppedBeforeTheRestartIsNotTakenUp() {
        ListeningRestart.tell(context, Store(null), now, sdk = 29) { resumed += it }
        assertEquals(0, resumed.size)
        assertEquals(0, noticesUp())
    }

    @Test
    fun aStartThePhoneRefusesFallsBackToTheNotice() {
        ListeningRestart.tell(context, live(), now, sdk = 29) { throw IllegalStateException("refused") }
        waitFor { noticesUp() == 1 }
        assertEquals(1, noticesUp())
    }

    private fun waitFor(done: () -> Boolean) {
        val deadline = System.currentTimeMillis() + 3_000
        while (!done() && System.currentTimeMillis() < deadline) Thread.sleep(50)
    }
}
