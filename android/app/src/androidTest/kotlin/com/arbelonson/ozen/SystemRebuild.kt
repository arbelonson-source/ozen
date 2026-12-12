package com.arbelonson.ozen

import android.content.res.Configuration
import android.view.Surface
import androidx.compose.ui.test.junit4.ComposeTestRule
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.runner.lifecycle.ActivityLifecycleMonitorRegistry
import androidx.test.runner.lifecycle.Stage

fun ComposeTestRule.waitForTheSystemRebuildAt(fontScale: Float) {
    waitUntil(10_000) {
        var scale: Float? = null
        InstrumentationRegistry.getInstrumentation().runOnMainSync {
            scale = ActivityLifecycleMonitorRegistry.getInstance().getActivitiesInStage(Stage.RESUMED).firstOrNull()?.resources?.configuration?.fontScale
        }
        scale == fontScale
    }
}

fun ComposeTestRule.turnTheScreen(sideways: Boolean) {
    val instrumentation = InstrumentationRegistry.getInstrumentation()
    val rotation = if (sideways) Surface.ROTATION_90 else Surface.ROTATION_0
    var wanted = Configuration.ORIENTATION_UNDEFINED
    instrumentation.runOnMainSync {
        val activity = checkNotNull(
            ActivityLifecycleMonitorRegistry.getInstance().getActivitiesInStage(Stage.RESUMED).firstOrNull(),
        )
        val current = activity.resources.configuration.orientation
        val display = checkNotNull(activity.window.decorView.display)
        val isQuarterTurn = display.rotation == Surface.ROTATION_90 || display.rotation == Surface.ROTATION_270
        val targetIsQuarterTurn = rotation == Surface.ROTATION_90
        wanted = when (current) {
            Configuration.ORIENTATION_PORTRAIT -> if (isQuarterTurn == targetIsQuarterTurn) current else Configuration.ORIENTATION_LANDSCAPE
            Configuration.ORIENTATION_LANDSCAPE -> if (isQuarterTurn == targetIsQuarterTurn) current else Configuration.ORIENTATION_PORTRAIT
            else -> error("Cannot rotate the test screen from orientation $current")
        }
    }
    instrumentation.uiAutomation.setRotation(rotation)
    waitUntil(10_000) {
        var turned = false
        instrumentation.runOnMainSync {
            val shown = ActivityLifecycleMonitorRegistry.getInstance().getActivitiesInStage(Stage.RESUMED).firstOrNull()
            turned = shown?.resources?.configuration?.orientation == wanted && shown.window.decorView.isAttachedToWindow
        }
        turned
    }
}
