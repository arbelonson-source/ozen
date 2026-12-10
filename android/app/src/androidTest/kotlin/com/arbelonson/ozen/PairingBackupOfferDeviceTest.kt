package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.BackupModelStatus
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.PhoneModelCatalog
import com.arbelonson.ozen.core.UILanguage
import kotlinx.coroutines.flow.MutableStateFlow
import org.junit.After
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class PairingBackupOfferDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val app = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as OzenApplication
    private val languageBefore = Localization.language

    private val backup = object : PhoneBackup {
        override val backupStatus = MutableStateFlow<BackupModelStatus>(BackupModelStatus.Missing(575))

        override fun refreshBackup() {}

        override fun backupSizeMegabytes() = 575

        override fun downloadBackup() = false
    }

    @Before
    fun english() {
        Localization.language = UILanguage.English
    }

    @After
    fun putBack() {
        compose.runOnUiThread { app.pairing.paired.value = false }
        Localization.language = languageBefore
    }

    private fun ask() {
        val variant = PhoneModelCatalog.recommended(UILanguage.Hebrew).variant
        compose.runOnUiThread { compose.activity.setContent { PairingDialogs(app.pairing, backup, UILanguage.Hebrew, variant) } }
        compose.runOnUiThread { app.pairing.paired.value = true }
    }

    private fun theLookFinishes(status: BackupModelStatus) {
        backup.backupStatus.value = status
        compose.waitForIdle()
    }

    @Test
    fun aLookThatFinishesAfterTheQuestionOpensAndFindsTheBackupMakesNoOffer() {
        backup.backupStatus.value = BackupModelStatus.NotNeeded
        ask()
        compose.onNodeWithText("Close").assertExists()
        theLookFinishes(BackupModelStatus.Ready)
        compose.onNodeWithText("Download the backup").assertDoesNotExist()
        compose.onNodeWithText("Close").assertExists()
    }

    @Test
    fun aLookThatFinishesAfterTheQuestionOpensAndFindsNoBackupOffersIt() {
        backup.backupStatus.value = BackupModelStatus.NotNeeded
        ask()
        compose.onNodeWithText("Download the backup").assertDoesNotExist()
        theLookFinishes(BackupModelStatus.Missing(575))
        compose.onNodeWithText("Download the backup").assertExists()
    }

    @Test
    fun theOfferGoesAwayWhenTheLookAtThePhoneFindsTheBackupThere() {
        ask()
        compose.onNodeWithText("Download the backup").assertExists()
        backup.backupStatus.value = BackupModelStatus.Ready
        compose.waitForIdle()
        compose.onNodeWithText("Download the backup").assertDoesNotExist()
        compose.onNodeWithText("Close").assertExists()
    }
}
