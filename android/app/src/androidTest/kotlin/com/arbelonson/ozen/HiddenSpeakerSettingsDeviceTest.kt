package com.arbelonson.ozen

import android.net.Uri
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.InputMode
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalInputModeManager
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertHasClickAction
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsFocused
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasAnyDescendant
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performKeyInput
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.test.pressKey
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.SavedSpeaker
import com.arbelonson.ozen.core.SettingsStore
import com.arbelonson.ozen.core.SpeakerProfile
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.ui.OzenTheme
import java.io.File
import java.util.concurrent.CopyOnWriteArrayList
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class HiddenSpeakerSettingsDeviceTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext

    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    @get:Rule
    val work = TemporaryFolder(context.cacheDir)

    private fun profile(name: String, index: Int, length: Int = 512) =
        SpeakerProfile(name = name, embedding = FloatArray(length).apply { this[index] = 1f })

    private fun settings() = SettingsHolder(SettingsStore(File(work.root, "settings.json")))

    private fun save(vararg profiles: SpeakerProfile) {
        assertTrue(settings().changeAndSave { it.speakerProfiles = profiles.toList() })
    }

    private fun recording(name: String, clip: String): Uri {
        val samples = DeviceClips.asset(clip)
        val file = work.newFile(name)
        DeviceClips.writeWav(file, samples + samples + samples)
        return Uri.fromFile(file)
    }

    private fun withSpeakers(
        rtlKeyboard: Boolean = false,
        book: (CaptionSession) -> SpeakerBook = { it },
        test: (CaptionSession, SettingsHolder) -> Unit,
    ) {
        val holder = settings()
        val previous = Localization.language
        val session = compose.runOnUiThread {
            CaptionSession(
                context, holder,
                HomeServerCodeStore(File(work.root, "code"), KeystoreCodeCipher()),
                CloudKeyStore(File(work.root, "keys"), KeystoreCodeCipher()),
                ClipAudio(FloatArray(0)),
                modelFolder = File(work.root, "models"),
                historyFolder = File(work.root, "history"),
                journalFile = File(work.root, "journal"),
                problemAudioFolder = File(work.root, "audio"),
            )
        }
        try {
            val speakers = book(session)
            compose.runOnUiThread {
                Localization.language = UILanguage.English
                compose.activity.setContent {
                    val current by holder.current.collectAsState()
                    val input = LocalInputModeManager.current
                    if (rtlKeyboard) DisposableEffect(input) {
                        val before = input.inputMode
                        input.requestInputMode(InputMode.Keyboard)
                        onDispose { input.requestInputMode(before) }
                    }
                    CompositionLocalProvider(
                        LocalDensity provides Density(LocalDensity.current.density, fontScale = 2f),
                        LocalLayoutDirection provides if (rtlKeyboard) LayoutDirection.Rtl else LocalLayoutDirection.current,
                    ) {
                        OzenTheme(dark = false) {
                            Column(Modifier.width(320.dp).verticalScroll(rememberScrollState())) {
                                SavedSpeakersSection(current.speakerProfiles, speakers, onAdd = {})
                            }
                        }
                    }
                }
            }
            test(session, holder)
        } finally {
            compose.runOnUiThread {
                compose.activity.setContent {}
                Localization.language = previous
                session.close()
            }
            assertTrue(holder.waitForWrites())
        }
    }

    private fun hide(name: String, warning: String? = null) = compose.onNodeWithTag("hideSpeaker:$name")
        .performScrollTo().assertIsDisplayed().assertHeightIsAtLeast(48.dp)
        .assert(SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Switch))
        .assert(hasContentDescription("\u2068$name\u2069 — Don't caption this person", substring = warning != null))
        .also { if (warning != null) it.assert(hasContentDescription(warning, substring = true)) }

    @Test
    fun theDamagedCopyButtonAsksFirstAndRemovesOnlyThatCopy() {
        save()
        val settingsFile = File(work.root, "settings.json")
        val damaged = SettingsStore(settingsFile).damagedCopy
        val title = "Delete damaged settings copy"
        val button = hasText(title) and hasClickAction() and hasAnyAncestor(isDialog()).not()
        val checks = CopyOnWriteArrayList<Boolean>()
        val observed = { session: CaptionSession ->
            object : SpeakerBook by session {
                override suspend fun hasDamagedSettingsCopy() = session.hasDamagedSettingsCopy().also { checks.add(it) }
            }
        }
        withSpeakers(book = observed) { _, _ ->
            compose.waitUntil(5_000) { checks.isNotEmpty() }
            compose.onNode(button).assertDoesNotExist()
        }
        damaged.writeText("{ not settings")
        val kept = settingsFile.readBytes()
        withSpeakers { _, _ ->
            compose.waitUntil(5_000) { compose.onAllNodes(button).fetchSemanticsNodes().isNotEmpty() }
            compose.onNode(button).performScrollTo().assertIsDisplayed().performClick()
            compose.onNode(hasText(title) and hasAnyAncestor(isDialog())).assertIsDisplayed()
            compose.onNode(hasText("Cancel") and hasAnyAncestor(isDialog())).performClick()
            compose.onNode(isDialog()).assertDoesNotExist()
            assertEquals("{ not settings", damaged.readText())
            compose.onNode(button).performScrollTo().assertIsDisplayed().performClick()
            compose.onNode(hasText("Delete") and hasAnyAncestor(isDialog())).performClick()
            compose.waitUntil(5_000) { compose.onAllNodes(button).fetchSemanticsNodes().isEmpty() }
            assertFalse(damaged.exists())
            assertArrayEquals(kept, settingsFile.readBytes())
        }
    }

    @Test
    fun aRightToLeftNameStaysIntactWhenTheSwitchIsInEnglish() {
        val reader = profile("דנה 2", 0)
        save(reader)
        withSpeakers { _, _ ->
            hide(reader.name).assertIsOff().performClick()
            hide(reader.name).assertIsOn()
        }
        assertEquals(listOf(reader.copy(hidden = true)), settings().current.value.speakerProfiles)
    }

    @Test
    fun keyboardHidesOnlyTheRenamedReaderAfterCancellingDeleteInRtl() {
        val renamed = profile("Reader", 0)
        val guest = profile("Dani", 1)
        save(renamed.copy(name = "Dana"), guest)
        withSpeakers(rtlKeyboard = true) { _, holder ->
            fun awaitFocus(active: Boolean) = compose.waitUntil(5_000) { compose.runOnUiThread { compose.activity.hasWindowFocus() == active } }
            val name = compose.onNodeWithText("Dana")
            name.performSemanticsAction(SemanticsActions.RequestFocus)
            name.assertIsDisplayed().assertIsFocused().performKeyInput { pressKey(Key.Enter) }
            compose.onNode(hasSetTextAction() and hasAnyAncestor(isDialog())).performTextReplacement("Reader")
            compose.onNode(hasText("Save") and hasAnyAncestor(isDialog())).performSemanticsAction(SemanticsActions.OnClick)
            compose.onNode(isDialog()).assertDoesNotExist()
            awaitFocus(true)
            val delete = compose.onNode(hasContentDescription("Delete Reader"))
            delete.performSemanticsAction(SemanticsActions.RequestFocus)
            delete.assertIsDisplayed().assertIsFocused().performKeyInput { pressKey(Key.Enter) }
            compose.onNodeWithText("Delete Reader from saved speakers?").assertExists()
            awaitFocus(false)
            val cancel = compose.onNode(hasText("Cancel") and hasAnyAncestor(isDialog()))
            cancel.performSemanticsAction(SemanticsActions.RequestFocus)
            cancel.assertIsFocused().performKeyInput { pressKey(Key.Enter) }
            compose.onNode(isDialog()).assertDoesNotExist()
            awaitFocus(true)
            delete.assertIsDisplayed().assertIsFocused()
            assertEquals(listOf(renamed, guest), holder.current.value.speakerProfiles)
            val toggle = compose.onNodeWithTag("hideSpeaker:Reader")
            toggle.performSemanticsAction(SemanticsActions.RequestFocus)
            toggle.assertIsFocused().assertIsDisplayed().assertIsOff().performKeyInput { pressKey(Key.Enter) }
            hide("Reader").assertIsFocused().assertIsOn()
            hide("Dani").assertIsOff()
        }
        assertEquals(listOf(renamed.copy(hidden = true), guest), settings().current.value.speakerProfiles)
    }

    @Test
    fun oneSwitchCoversEveryPrintAndRemembersBothChoicesAcrossSessions() {
        val first = profile("Dana", 0)
        val guest = profile("Dani", 1)
        val second = profile("Dana", 2)
        save(first, guest, second)
        val hidden = listOf(first.copy(hidden = true), guest, second.copy(hidden = true))
        withSpeakers { _, holder ->
            hide("Dani").assertIsOff()
            hide("Dana").assertIsOff().assertIsEnabled().assertHasClickAction().performClick()
            hide("Dana").assertIsOn()
            hide("Dani").assertIsOff()
            assertEquals(hidden, holder.current.value.speakerProfiles)
        }
        withSpeakers { _, holder ->
            assertEquals(hidden, holder.current.value.speakerProfiles)
            hide("Dani").assertIsOff()
            hide("Dana").assertIsOn().performClick()
            hide("Dana").assertIsOff()
        }
        assertEquals(listOf(first, guest, second), settings().current.value.speakerProfiles)
    }

    @Test
    fun aLegacyPrintCanBeUnhiddenButHidingNeedsARecognizableVoice() {
        save(
            profile("Dana", 0, 192).copy(hidden = true),
            profile("Dani", 1, 192),
            SpeakerProfile(name = "Noa", embedding = FloatArray(512), hidden = true),
            SpeakerProfile(name = "Oren", embedding = FloatArray(512)),
            profile("Oren", 2, 192),
            profile("Ari", 0, 192).copy(hidden = true),
            profile("Ari", 1).copy(hidden = true),
        )
        val warning = "This voice cannot be recognized. Their words may still appear. Choose “Add speaker” and use the same name."
        withSpeakers { _, _ ->
            hide("Dani").assertIsOff().assertIsNotEnabled()
            hide("Oren").assertIsOff().assertIsNotEnabled()
            for (name in listOf("Dana", "Noa")) {
                val note = compose.onNode(hasText(warning) and hasAnyAncestor(hasTestTag("savedSpeaker:$name")), useUnmergedTree = true)
                note.performScrollTo().assertIsDisplayed()
                compose.onNodeWithText(warning).assertDoesNotExist()
                hide(name, warning).assertIsOn().assertIsEnabled().assertHasClickAction().performClick()
                hide(name).assertIsOff().assertIsNotEnabled().assert(!hasContentDescription(warning, substring = true))
                note.assertDoesNotExist()
            }
            hide("Ari").assertIsOn().assertIsEnabled().assert(!hasContentDescription(warning, substring = true))
            compose.onNodeWithText(warning, useUnmergedTree = true).assertDoesNotExist()
            hide("Ari").performClick()
            hide("Ari").assertIsOff().assertIsEnabled()
        }
        assertTrue(settings().current.value.speakerProfiles.none { it.hidden })
    }

    @Test
    fun renamingKeepsHidingAndAMixedMergeExplainsItWillTurnOff() {
        val reader = profile("Reader", 0).copy(hidden = true)
        // Dani was already merged. The first print alone would wrongly suggest both people are hidden.
        val first = profile("Dani", 1).copy(hidden = true)
        val second = profile("Dani", 2)
        save(reader, first, second)
        withSpeakers { _, holder ->
            val save = compose.onNode(hasText("Save") and hasAnyAncestor(isDialog()))
            fun rename(from: String, to: String) {
                compose.onNodeWithText(from).performScrollTo().performClick()
                compose.onNode(hasSetTextAction() and hasAnyAncestor(isDialog())).performTextReplacement(to)
                save.performClick()
            }
            rename("Reader", "Dana")
            hide("Dana").assertIsOn()
            hide("Dani").assertIsOff()
            rename("Dana", "dani")
            val merge = isDialog() and hasAnyDescendant(hasText("Merge"))
            compose.onNode(hasText("Don't caption this person — Off", substring = true) and hasAnyAncestor(merge)).assertIsDisplayed()
            compose.onNode(hasText("Cancel") and hasAnyAncestor(merge)).performClick()
            assertEquals(listOf(reader.copy(name = "Dana"), first, second), holder.current.value.speakerProfiles)
            save.performClick()
            compose.onNode(hasText("Merge") and hasAnyAncestor(merge)).performClick()
            hide("Dani").assertIsOff()
            compose.onNodeWithTag("hideSpeaker:Dana").assertDoesNotExist()
        }
        assertEquals(listOf(reader.copy(name = "Dani"), first, second), settings().current.value.speakerProfiles)
    }

    @Test
    fun anImportedPrintStaysHiddenThroughRenameUntilJoinedWithAVisiblePerson() {
        save(profile("Dana", 0).copy(hidden = true), profile("Guest", 1))
        val recording = recording("DANA 2.wav", "speakerA_clip1.wav")
        withSpeakers { session, holder ->
            val result = runBlocking {
                withContext(Dispatchers.Main) { session.addRecordings(listOf(recording)) }
            }
            assertEquals(mapOf("Dana" to 1), result.added)
            hide("Dana").assertIsOn()
            compose.runOnIdle { session.renameSpeaker("Dana", "Reader") }
            hide("Reader").assertIsOn()
            val renamed = holder.current.value.speakerProfiles.filter { it.name == "Reader" }
            assertEquals(2, renamed.size)
            assertTrue(renamed.all { it.hidden })
            compose.runOnIdle { session.renameSpeaker("Reader", "Guest") }
            hide("Guest").assertIsOff()
            compose.onNodeWithTag("hideSpeaker:Reader").assertDoesNotExist()
        }
        val merged = SavedSpeaker.grouping(settings().current.value.speakerProfiles).single()
        assertEquals("Guest", merged.name)
        assertEquals(3, merged.profileIDs.size)
        assertTrue(!merged.isHidden)
    }

    @Test
    fun aVisibleSpeakerKeepsTheSavedSpellingWhenAnotherRecordingUsesLowercase() {
        val first = profile("Mom", 0)
        save(first)
        val file = recording("mom 2.wav", "speakerA_clip1.wav")
        withSpeakers { session, _ ->
            val result = runBlocking(Dispatchers.Main) { session.addRecordings(listOf(file)) }
            assertEquals(mapOf("Mom" to 1), result.added)
        }
        val saved = settings().current.value.speakerProfiles
        assertEquals(first, saved.first())
        assertEquals(listOf("Mom", "Mom"), saved.map { it.name })
        assertEquals(2, saved.map { it.id }.distinct().size)
        assertTrue(saved.none { it.hidden })
    }

    @Test
    fun filesWithTheSameNameStayTogetherWhenAVisiblePersonIsRenamed() {
        save(profile("Dana", 0))
        val files = listOf("Dana.wav", "Dana 2.wav", "dana 3.wav").map { recording(it, "speakerA_clip1.wav") }
        withSpeakers { session, _ ->
            val result = runBlocking(Dispatchers.Main) {
                val importing = async(start = CoroutineStart.UNDISPATCHED) { session.addRecordings(files) }
                assertTrue(importing.isActive)
                session.renameSpeaker("Dana", "Reader")
                importing.await()
            }
            assertEquals(mapOf("Dana" to 2, "dana" to 1), result.added)
            assertTrue(result.unusable.isEmpty())
        }
        val saved = settings().current.value.speakerProfiles
        assertEquals(listOf("Reader", "Dana", "Dana", "dana"), saved.map { it.name })
        assertTrue(saved.none { it.hidden })
    }

    @Test
    fun aPendingImportFollowsTheVisibleSpeakerWhenAHiddenGuestTakesTheirName() {
        checkPendingImportFollowsReader("Dana 2.wav", hiddenGuest = true)
    }

    @Test
    fun aLowercaseImportFollowsTheOriginalSpeakerWhenAnotherVisiblePersonTakesTheirName() {
        checkPendingImportFollowsReader("dana 1.wav", hiddenGuest = false)
    }

    private fun checkPendingImportFollowsReader(fileName: String, hiddenGuest: Boolean) {
        val dana = profile("Dana", 0)
        val guest = profile("Guest", 1).copy(hidden = hiddenGuest)
        save(dana, guest)
        val recording = recording(fileName, "speakerA_clip1.wav")
        withSpeakers { session, _ ->
            val result = runBlocking(Dispatchers.Main) {
                val importing = async(start = CoroutineStart.UNDISPATCHED) { session.addRecordings(listOf(recording)) }
                assertTrue(importing.isActive)
                session.renameSpeaker("Dana", "Reader")
                session.renameSpeaker("Guest", "Dana")
                importing.await()
            }
            assertEquals(mapOf("Reader" to 1), result.added)
            assertTrue(result.unusable.isEmpty())
            hide("Reader").assertIsOff()
            if (hiddenGuest) hide("Dana").assertIsOn() else hide("Dana").assertIsOff()
            compose.onNodeWithTag("hideSpeaker:dana").assertDoesNotExist()
        }
        val saved = settings().current.value.speakerProfiles
        assertEquals(dana.copy(name = "Reader"), saved.single { it.id == dana.id })
        assertEquals(guest.copy(name = "Dana"), saved.single { it.id == guest.id })
        val imported = saved.single { it.id != dana.id && it.id != guest.id }
        assertEquals("Reader", imported.name)
        assertTrue(!imported.hidden)
    }

    @Test
    fun aNewRecordingCannotJoinAHiddenGuestRenamedWhileItLoads() {
        val guest = profile("Guest", 1).copy(hidden = true)
        save(guest)
        val recording = recording("dana.wav", "speakerA_clip1.wav")
        withSpeakers { session, _ ->
            hide("Guest").assertIsOn()
            val result = runBlocking(Dispatchers.Main) {
                val importing = async(start = CoroutineStart.UNDISPATCHED) { session.addRecordings(listOf(recording)) }
                assertTrue(importing.isActive)
                session.renameSpeaker("Guest", "Dana")
                importing.await()
            }
            assertTrue(result.added.isEmpty())
            assertEquals(listOf("dana.wav"), result.unusable)
            hide("Dana").assertIsOn()
        }
        assertEquals(listOf(guest.copy(name = "Dana")), settings().current.value.speakerProfiles)
    }

    @Test
    fun renamingAndDeletingHiddenPeopleDuringImportCannotBringTheirOldNamesBack() {
        val dana = profile("Dana", 0).copy(hidden = true)
        save(dana, profile("Noa", 1), profile("Alex", 2).copy(hidden = true))
        val recordings = listOf(
            recording("DANA 2.wav", "speakerA_clip1.wav"),
            recording("Noa.wav", "speakerB_clip1.wav"),
            recording("Alex.wav", "speakerB_clip1.wav"),
        )
        withSpeakers { session, _ ->
            val result = runBlocking(Dispatchers.Main) {
                // Run up to the first file read. Edit before the import resumes on Main.
                val importing = async(start = CoroutineStart.UNDISPATCHED) { session.addRecordings(recordings) }
                assertTrue(importing.isActive)
                session.renameSpeaker("Dana", "Reader")
                session.setSpeakerHidden("Noa", true)
                session.removeSpeaker("Noa")
                session.removeSpeaker("Alex")
                importing.await()
            }
            assertEquals(mapOf("Reader" to 1), result.added)
            assertEquals(listOf("Noa.wav", "Alex.wav"), result.unusable)
            hide("Reader").assertIsOn()
        }
        val saved = settings().current.value.speakerProfiles
        assertEquals(listOf("Reader", "Reader"), saved.map { it.name })
        assertEquals(dana.id, saved.first().id)
        assertTrue(saved.all { it.hidden })
    }
}
