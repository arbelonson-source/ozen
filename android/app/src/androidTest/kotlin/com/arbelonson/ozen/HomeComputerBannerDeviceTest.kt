package com.arbelonson.ozen

import android.os.SystemClock
import androidx.activity.compose.setContent
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.arbelonson.ozen.core.HomeServerUpdateNotice
import java.util.concurrent.CopyOnWriteArrayList
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class HomeComputerBannerDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val announced = CopyOnWriteArrayList<Long>()
    private val announceBefore = ScreenReader.announce
    private val isOnBefore = ScreenReader.isOn

    @Volatile
    private var readerOn = true

    @Before
    fun listen() {
        ScreenReader.forgetSaid()
        ScreenReader.isOn = { readerOn }
        ScreenReader.announce = { _, text -> if (text == HomeServerUpdateNotice.spoken()) announced += SystemClock.elapsedRealtime() }
    }

    @After
    fun putBack() {
        ScreenReader.announce = announceBefore
        ScreenReader.isOn = isOnBefore
        ScreenReader.forgetSaid()
        AnnouncementHold.heldUntil = 0L
    }

    @Test
    fun theNoticeWaitsForASafetyAlertsHold() {
        AnnouncementHold.holdFor(3_000)
        val holdEnds = AnnouncementHold.heldUntil
        compose.runOnUiThread { compose.activity.setContent { HomeComputerOutOfDateBanner("10.0.0.5", {}, {}) } }
        compose.waitUntil(8_000) { announced.isNotEmpty() }
        assertTrue("said ${holdEnds - announced.first()} ms before the hold ended", announced.first() >= holdEnds)
    }

    @Test
    fun theNoticeIsSaidWhenTheScreenReaderIsTurnedOnAfterItAppeared() {
        readerOn = false
        var talkBack by mutableStateOf(false)
        compose.runOnUiThread { compose.activity.setContent { HomeComputerOutOfDateBanner("10.0.0.5", {}, {}, talkBack) } }
        compose.waitForIdle()
        assertEquals(0, announced.size)
        readerOn = true
        talkBack = true
        compose.waitUntil(5_000) { announced.size == 1 }
    }
}
