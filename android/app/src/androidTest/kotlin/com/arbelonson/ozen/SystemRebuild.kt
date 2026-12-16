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
    instrumentation.uiAutomation.setRotation(if (sideways) Surface.ROTATION_90 else Surface.ROTATION_0)
    val wanted = if (sideways) Configuration.ORIENTATION_LANDSCAPE else Configuration.ORIENTATION_PORTRAIT
    waitUntil(10_000) {
        var turned = false
        instrumentation.runOnMainSync {
            val shown = ActivityLifecycleMonitorRegistry.getInstance().getActivitiesInStage(Stage.RESUMED).firstOrNull()
            turned = shown?.resources?.configuration?.orientation == wanted && shown.window.decorView.isAttachedToWindow
        }
        turned
    }
}
