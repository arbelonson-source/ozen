package com.arbelonson.ozen

import android.os.Looper
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.util.concurrent.CopyOnWriteArrayList
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ModelFactsThreadDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    @After
    fun putBack() {
        onModelFactPublished = null
    }

    @Test
    fun theModelOfferAndSizeReachTheScreenOnTheMainThreadUnderTheOlderTestRule() {
        val published = CopyOnWriteArrayList<Pair<String, Boolean>>()
        onModelFactPublished = { fact, _ -> published += fact to (Looper.myLooper() == Looper.getMainLooper()) }
        compose.activityRule.scenario.recreate()
        compose.waitUntil(10_000) { published.map { it.first }.containsAll(listOf("offer", "inUse")) }
        assertEquals("reached the screen off the main thread", emptyList<Pair<String, Boolean>>(), published.filterNot { it.second })
    }
}
