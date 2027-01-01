package com.arbelonson.ozen

import android.app.NotificationManager
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.lifecycle.Lifecycle
import com.arbelonson.ozen.core.AppLanguage
import com.arbelonson.ozen.core.SoundAlertPreferences
import org.junit.Rule
import org.junit.Test

class ImportantChannelDeviceTest {
    @get:Rule val compose = createAndroidComposeRule<MainActivity>()

    @Test fun blockedImportantGroupIsNamedOnReturn() {
        val settings = (compose.activity.application as OzenApplication).settings
        val before = settings.current.value
        val allowed = AlertNotifier.allowed
        val important = AlertNotifier.importantChannelImportance
        val emergency = AlertNotifier.emergencyWarning
        val title = "Important alerts are off"
        try {
            AlertNotifier.allowed = { true }
            AlertNotifier.emergencyWarning = { _, _, _ -> EmergencyChannelNotice.Warning.None }
            AlertNotifier.importantChannelImportance = { null }
            compose.runOnIdle {
                settings.change {
                    it.hasCompletedOnboarding = true
                    it.appLanguage = AppLanguage.English
                    it.notifyWhenInBackground = true
                    it.soundAlerts = SoundAlertPreferences()
                }
            }
            compose.activityRule.scenario.recreate()
            compose.onNodeWithText(title).assertDoesNotExist()
            compose.activityRule.scenario.moveToState(Lifecycle.State.CREATED)
            AlertNotifier.importantChannelImportance = { NotificationManager.IMPORTANCE_NONE }
            compose.activityRule.scenario.moveToState(Lifecycle.State.RESUMED)
            compose.onNodeWithText(title).assertIsDisplayed()
            compose.onNodeWithText("Baby crying", substring = true).assertIsDisplayed()
            compose.onNodeWithText("Doorbell", substring = true).assertIsDisplayed()
            compose.activityRule.scenario.moveToState(Lifecycle.State.CREATED)
            AlertNotifier.importantChannelImportance = { NotificationManager.IMPORTANCE_HIGH }
            compose.activityRule.scenario.moveToState(Lifecycle.State.RESUMED)
            compose.onNodeWithText(title).assertDoesNotExist()
        } finally {
            AlertNotifier.allowed = allowed
            AlertNotifier.emergencyWarning = emergency
            AlertNotifier.importantChannelImportance = important
            settings.change {
                it.hasCompletedOnboarding = before.hasCompletedOnboarding
                it.appLanguage = before.appLanguage
                it.notifyWhenInBackground = before.notifyWhenInBackground
                it.soundAlerts = before.soundAlerts
            }
        }
    }
}
