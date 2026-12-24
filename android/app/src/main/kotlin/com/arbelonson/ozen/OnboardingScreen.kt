package com.arbelonson.ozen

import android.os.Build
import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.PagerState
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.layout.height
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Forum
import androidx.compose.material.icons.rounded.Groups
import androidx.compose.material.icons.rounded.Hearing
import androidx.compose.material.icons.rounded.Keyboard
import androidx.compose.material.icons.rounded.Mic
import androidx.compose.material.icons.rounded.NotificationsActive
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material.icons.rounded.Speed
import androidx.compose.material.icons.rounded.Translate
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.produceState
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.arbelonson.ozen.core.AlertSuggestions
import com.arbelonson.ozen.core.AppSettings
import com.arbelonson.ozen.core.ByteSize
import com.arbelonson.ozen.core.FirstRunNote
import com.arbelonson.ozen.core.HebrewText
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.MicrophoneAsk
import com.arbelonson.ozen.core.OnboardingModelNote
import com.arbelonson.ozen.core.OnboardingNotificationAdvice
import com.arbelonson.ozen.core.OnboardingPage
import com.arbelonson.ozen.core.OnboardingPlan
import com.arbelonson.ozen.core.PhoneCheckState
import com.arbelonson.ozen.core.PhoneModelCatalog
import com.arbelonson.ozen.core.PhoneModelLanguage
import com.arbelonson.ozen.core.PhoneModelSwitch
import com.arbelonson.ozen.core.SpokenLanguageNote
import com.arbelonson.ozen.core.StorageSpaceGate
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.core.audioLeavesPhone
import com.arbelonson.ozen.core.firstRunNote
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.IconBadge
import com.arbelonson.ozen.ui.OzenSpacing
import com.arbelonson.ozen.ui.PrimaryButton
import com.arbelonson.ozen.ui.SettingsGroup
import com.arbelonson.ozen.ui.TonalButton
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle

/**
 * First launch, as on the iPhone: short pages in large type saying what the
 * app is and how it works, the language people around her speak, the
 * microphone asked for with a reason (and the
 * notifications that reach her while the phone is put away), her name for
 * the alert that buzzes when she is called, and go. The iPhone's page for
 * choosing the engine is left out (Settings has that choice); a page for
 * the phone's own speech model comes after the language.
 *
 * [microphone] and [notifications] are null until asked, then whether the
 * phone said yes. Skip and Start both finish; the caption screen then
 * starts the captions on its first appearance, as on the iPhone.
 */
@Composable
internal fun OnboardingScreen(
    settings: AppSettings,
    microphone: Boolean?,
    notifications: Boolean?,
    microphoneCanAskAgain: Boolean,
    onApproveMicrophone: () -> Unit,
    onApproveNotifications: () -> Unit,
    onOpenPhoneSettings: () -> Unit,
    onOpenNotificationSettings: () -> Unit,
    onSpokenLanguage: (UILanguage) -> Unit,
    phoneModels: PhoneModels,
    onAddName: (String) -> Unit,
    onAddAlert: (String) -> Unit,
    onFinish: () -> Unit,
) {
    val pages = OnboardingPlan.pages(settings.engine)
    val languagePage = pages.indexOf(OnboardingPage.Language)
    val namePage = pages.indexOf(OnboardingPage.Name)
    val pager = rememberPagerState(pageCount = { pages.size })
    val turning = rememberCoroutineScope()
    val focusManager = LocalFocusManager.current
    // The iPhone's pages swipe back to the one before; Back does the same
    // here, and only on the first page leaves the app.
    BackHandler(enabled = pager.currentPage > 0) {
        turning.launch { pager.animateScrollToPage(pager.currentPage - 1) }
    }
    val nameDraft = rememberSaveable { mutableStateOf("") }
    val addName by rememberUpdatedState(onAddName)
    val addDraft = {
        if (nameDraft.value.isNotBlank()) addName(nameDraft.value.trim())
        nameDraft.value = ""
    }
    // As on the iPhone, finishing by any route, Skip from the first page
    // included, first checks a phone never checked: only the model page
    // ran the check, so a phone too weak for the default model kept it.
    // The check leaves a model picked on purpose alone. It takes about ten
    // seconds, shown and said above the buttons; taps meanwhile do nothing.
    // A check made on another phone, whose settings came over with a move to
    // this one, does not count.
    var finishing by remember { mutableStateOf(false) }
    val phoneCheck by phoneModels.check.collectAsStateWithLifecycle()
    val latestSettings by rememberUpdatedState(settings)
    val finishNow by rememberUpdatedState(onFinish)
    val finish = {
        if (!finishing) {
            finishing = true
            addDraft()
            turning.launch {
                if (OnboardingPlan.runsPhoneTest(latestSettings.engine) && latestSettings.phoneSpeedOn(Build.MODEL.orEmpty()) == null) {
                    phoneModels.runCheck(thenChooseBest = true)
                    phoneModels.check.first { it !is PhoneCheckState.Running }
                }
                finishNow()
            }
        }
    }
    // A name typed and then "Next" or a swipe instead of "Add" was dropped
    // on the iPhone, and the name alert never came.
    LaunchedEffect(pager) {
        snapshotFlow { pager.currentPage }.collect { if (it != namePage) addDraft() }
    }
    // As on the iPhone, a screen reader hears which page a turn landed on:
    // the focus stays on Next, so nothing else says the page changed.
    val context = LocalContext.current
    LaunchedEffect(pager) {
        snapshotFlow { pager.settledPage }.drop(1).collect { page ->
            if (ScreenReader.isOn(context)) {
                ScreenReader.announce(context, tr("עמוד %1 מתוך %2: %3", "Page %1 of %2: %3", listOf("${page + 1}", "${pages.size}", pageTitle(pages[page]))))
            }
        }
    }
    Surface(modifier = Modifier.fillMaxSize()) {
        Column(modifier = Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing)) {
            HorizontalPager(state = pager, modifier = Modifier.weight(1f)) { page ->
                when (pages[page]) {
                    OnboardingPage.Welcome -> Page(Icons.Rounded.Hearing, pageTitle(OnboardingPage.Welcome)) {
                        Body(tr("כתוביות בזמן אמת לכל שיחה.", "Live captions for conversation."))
                        Body(tr("מה שאומרים לידכם מופיע על המסך באותיות גדולות, תוך כדי הדיבור.", "What’s said near you appears on the screen, in large letters, as it’s spoken."))
                        if (settings.engine == TranscriptionEngineKind.HomeServer) {
                            Body(tr("הקול נשלח רק למחשב של המשפחה בבית, ורק בזמן שהכתוביות פועלות.", "The audio goes only to the family’s computer at home, and only while captions are on."))
                        } else if (!settings.audioLeavesPhone) {
                            Body(tr("כברירת מחדל, הכול קורה בתוך הטלפון.", "By default it all happens on the phone."))
                        }
                    }
                    OnboardingPage.HowItWorks -> Page(Icons.Rounded.Forum, pageTitle(OnboardingPage.HowItWorks)) {
                        SettingsGroup(dividerInset = 72.dp) {
                            item { Point(Icons.Rounded.Mic, tr("מניחים את הטלפון על השולחן, והכתוביות מופיעות מעצמן.", "Set the phone on the table, and the captions run on their own.")) }
                            item { Point(Icons.Rounded.Groups, tr("האפליקציה מבדילה בין דוברים ויכולה ללמוד את השמות שלהם.", "The app tells speakers apart and can learn their names.")) }
                            item { Point(Icons.Rounded.NotificationsActive, tr("היא מתריעה כשאומרים שמות שחשובים לכם, כשמצלצלים בדלת או כשיש אזעקה, ברטט שונה לכל אחד מהם.", "It alerts you to names that matter to you, and to a doorbell or alarm, with a different vibration for each.")) }
                            item { Point(Icons.Rounded.Keyboard, tr("ואפשר גם להקליד תשובה, והטלפון יקריא אותה בקול.", "And you can type a reply, and the phone will speak it aloud.")) }
                        }
                    }
                    OnboardingPage.Language -> LanguagePage(settings.spokenLanguage, onSpokenLanguage)
                    OnboardingPage.Model -> ModelPage(settings, phoneModels) {
                        focusManager.clearFocus()
                        turning.launch { pager.animateScrollToPage(pager.currentPage + 1) }
                    }
                    OnboardingPage.Microphone -> MicrophonePage(settings, microphone, notifications, microphoneCanAskAgain, onApproveMicrophone, onApproveNotifications, onOpenPhoneSettings, onOpenNotificationSettings)
                    OnboardingPage.Name -> NamePage(settings, nameDraft, addDraft, onAddAlert)
                    OnboardingPage.Ready -> Page(Icons.Rounded.CheckCircle, pageTitle(OnboardingPage.Ready)) {
                        val model = settings.phoneModel
                        val installedFiles by phoneModels.installed.collectAsStateWithLifecycle()
                        if (OnboardingPlan.showsDownloadNote(settings.engine, model.file, installedFiles)) {
                            Body(tr("בהפעלה הראשונה אוזן תוריד את מודל הדיבור: %1, %2. זה לוקח כמה דקות, וההתקדמות מוצגת על המסך. בפעמים הבאות הכתוביות יתחילו מיד.", "The first time it runs, Ozen will download the language model: %1, %2. This takes a few minutes and shows on the screen. After that, it starts instantly.", listOf(model.displayName, ByteSize.text(model.bytes))))
                        }
                        if (settings.engine.firstRunNote == FirstRunNote.HomeComputer) {
                            Body(tr("התחברתם בעזרת הקוד שסרקתם. הכתוביות מגיעות מהמחשב בבית.", "Connected with the code you scanned. Captions come from the computer at home."))
                        }
                        Body(tr("הכפתור למטה מפעיל את הכתוביות. בהצלחה, סבתא.", "The button below starts the captions. Good luck, Grandma."))
                    }
                }
            }
            (phoneCheck as? PhoneCheckState.Running)?.takeIf { finishing }?.let { running ->
                Column(
                    verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit),
                    modifier = Modifier.fillMaxWidth().padding(horizontal = OzenSpacing.Page),
                ) {
                    LinearProgressIndicator(progress = { running.fraction }, modifier = Modifier.fillMaxWidth())
                    Text(
                        tr("בודקים את הטלפון… %1%", "Testing this phone… %1%", listOf("${(running.fraction * 100).toInt()}")),
                        style = MaterialTheme.typography.bodyMedium,
                        modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
                    )
                }
            }
            Dots(pager, pages.size)
            Footer(
                pager,
                pages.size,
                // On a phone in another language, Skip before the language
                // page goes to it: the spoken language starts as Hebrew, and
                // someone who skipped from the first page got their English
                // or Arabic conversation as Hebrew-letter nonsense, after the
                // Hebrew model downloaded. From that page on, Skip finishes.
                onSkip = {
                    if (pager.currentPage < languagePage && Localization.language != settings.spokenLanguage) {
                        focusManager.clearFocus()
                        turning.launch { pager.animateScrollToPage(languagePage) }
                    } else {
                        finish()
                    }
                },
                onFinish = { finish() },
            )
        }
    }
}

@Composable
private fun MicrophonePage(
    settings: AppSettings,
    microphone: Boolean?,
    notifications: Boolean?,
    canAskAgain: Boolean,
    onApproveMicrophone: () -> Unit,
    onApproveNotifications: () -> Unit,
    onOpenPhoneSettings: () -> Unit,
    onOpenNotificationSettings: () -> Unit,
) {
    // Each answer is said as it arrives, the reason for the notification
    // question with an approved microphone: with TalkBack they appeared in
    // silence, as on the iPhone before 5d9855c9.
    // Keyed on what the page shows, not the bare answer: a second refusal
    // is "no" again, but the page turns to blocked with a Settings button.
    val context = LocalContext.current
    val shown = microphone?.let { MicrophoneAsk.next(granted = it, canAskAgain = canAskAgain) }
    var heard by remember { mutableStateOf(shown to notifications) }
    LaunchedEffect(shown, notifications) {
        val before = heard
        heard = shown to notifications
        if (ScreenReader.isOn(context)) {
            WalkthroughAnswers.said(before, shown to notifications).forEach { ScreenReader.announce(context, it) }
        }
    }
    // And brought into view: at large text, or held sideways, the answer and
    // the notification button landed below the screen's edge.
    Page(Icons.Rounded.Mic, pageTitle(OnboardingPage.Microphone), scrollsDownOn = shown?.let { "$it-$notifications" }) {
        Body(tr("כדי להציג כתוביות לשיחה, אוזן צריכה להאזין דרך המיקרופון.", "To caption the conversation, Ozen needs to listen through the microphone."))
        if (!settings.audioLeavesPhone) {
            Body(tr("הקול לא יוצא מהטלפון, ולא נשמר אלא אם מסמנים בעיה.", "The sound doesn’t leave the phone, and it isn’t kept unless you mark a problem."))
        }
        val ask = when (microphone) {
            true -> MicrophoneAsk.Granted
            false -> MicrophoneAsk.next(granted = false, canAskAgain = canAskAgain)
            null -> MicrophoneAsk.AskAgain
        }
        when (ask) {
            MicrophoneAsk.Granted -> {
                Status("✓ " + WalkthroughAnswers.microphoneApproved(), good = true)
                Body(WalkthroughAnswers.whyNotifications())
                when (notifications) {
                    true -> Status("✓ " + WalkthroughAnswers.notificationsApproved(), good = true)
                    false -> {
                        Body(WalkthroughAnswers.noNotifications())
                        if (OnboardingNotificationAdvice.showsSettingsButton(notifications)) {
                            TonalButton(tr("פתיחת הגדרות הטלפון", "Open phone settings"), onOpenNotificationSettings, Modifier.fillMaxWidth().testTag("onboarding-open-notification-settings"), icon = Icons.Rounded.Settings)
                        }
                    }
                    null -> TonalButton(tr("לאשר התראות", "Approve notifications"), onApproveNotifications, Modifier.fillMaxWidth(), icon = Icons.Rounded.NotificationsActive)
                }
            }
            MicrophoneAsk.OpenSettings -> {
                Status("✕ " + WalkthroughAnswers.microphoneBlocked(), good = false)
                Body(WalkthroughAnswers.blockedDetail())
                TonalButton(tr("פתיחת הגדרות הטלפון", "Open phone settings"), onOpenPhoneSettings, Modifier.fillMaxWidth(), icon = Icons.Rounded.Settings)
            }
            MicrophoneAsk.AskAgain -> {
                if (microphone == false) Body(WalkthroughAnswers.noMicrophone())
                Body(WalkthroughAnswers.microphoneChoice())
                PrimaryButton(tr("לאשר את המיקרופון", "Approve the microphone"), onApproveMicrophone, Modifier.fillMaxWidth(), icon = Icons.Rounded.Mic)
            }
        }
    }
}

/**
 * The alert for her name only works once someone has typed the name in,
 * and that screen is three levels deep in Settings; here it's asked for
 * while the family member setting the phone up is still holding it.
 */
@Composable
private fun NamePage(settings: AppSettings, draft: MutableState<String>, addDraft: () -> Unit, onAddAlert: (String) -> Unit) {
    Page(Icons.Rounded.NotificationsActive, pageTitle(OnboardingPage.Name)) {
        Body(tr("כשמישהו אומר את השם שלכם, הטלפון רוטט והשורה מסומנת, גם כשלא מסתכלים על המסך.", "When someone says your name, the phone vibrates and the line is highlighted, even when no one is looking at the screen."))
        NameAlertForm(settings, draft, addDraft, onAddAlert)
        Text(
            tr("אפשר להוסיף עוד מילים או למחוק מילים בהגדרות ← התראות ← מילים חשובות.", "More words can be added or removed in Settings → Alerts → Important words."),
            style = MaterialTheme.typography.bodyLarge,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}

/**
 * Her name typed, or one of the suggestions, as the iPhone's form: the
 * walkthrough's page and the caption screen's offer both use it. A typed
 * name goes through [addDraft]; a suggestion only becomes an alert.
 */
@Composable
internal fun NameAlertForm(settings: AppSettings, draft: MutableState<String>, addDraft: () -> Unit, onAddAlert: (String) -> Unit) {
    // Past the largest ordinary text size, one above the other, as the
    // iPhone's form at its accessibility sizes: beside it, German's
    // "Hinzufügen" left the field a few letters wide.
    val stacked = LocalDensity.current.fontScale > LARGEST_ORDINARY_FONT_SCALE
    val context = LocalContext.current
    val focusManager = LocalFocusManager.current
    // The field just empties, or a suggestion turns grey: as on the iPhone,
    // a screen reader hears that the word went in.
    val sayAdded = { word: String -> if (ScreenReader.isOn(context)) ScreenReader.announce(context, tr("נוסף: %1", "Added: %1", listOf(word))) }
    // The keyboard goes down with it, or at large text it covers the note
    // below that says what the phone will vibrate for.
    val addTyped = {
        val name = draft.value.trim()
        if (name.isEmpty() || AlertSuggestions.canBeFound(name)) {
            addDraft()
            focusManager.clearFocus()
            if (name.isNotEmpty()) sayAdded(name)
        }
    }
    val field = @Composable { modifier: Modifier ->
        OutlinedTextField(
            value = draft.value,
            onValueChange = { draft.value = it },
            label = { Text(tr("השם שלכם", "Your name")) },
            singleLine = true,
            textStyle = MaterialTheme.typography.titleMedium,
            shape = MaterialTheme.shapes.medium,
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
            keyboardActions = KeyboardActions(onDone = { addTyped() }),
            modifier = modifier,
        )
    }
    val add = @Composable { modifier: Modifier ->
        TonalButton(tr("הוספה", "Add"), addTyped, modifier, enabled = AlertSuggestions.canBeFound(draft.value))
    }
    val captionLanguage = settings.languageCode
    // A saved name keeps its warning once the field is cleared: the note
    // further down leaves it out, since it can never buzz.
    val otherLetters = HebrewText.isInOtherLetters(draft.value, captionLanguage) ||
        settings.keywordAlerts.any { it.isEnabled && HebrewText.isInOtherLetters(it.phrase, captionLanguage) }
    Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
        Column {
            if (stacked) {
                field(Modifier.fillMaxWidth())
                add(Modifier.fillMaxWidth().padding(top = 16.dp))
            } else {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    field(Modifier.weight(1f))
                    add(Modifier)
                }
            }
            // There while empty, so a screen reader hears the warning the
            // moment it appears; focus is still in the field.
            Box(Modifier.semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite }) {
                if (otherLetters) {
                    Text(
                        tr("הכתוביות נכתבות באותיות של שפת הדיבור, ולכן ייתכן שמילה שנכתבה באותיות אחרות לא תימצא אף פעם.", "Captions are written in the letters of the spoken language, so a word written in other letters may never be found."),
                        style = MaterialTheme.typography.bodyLarge,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(top = 16.dp),
                    )
                }
            }
            Box(Modifier.semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite }) {
                AlertSuggestions.severalWordsNote(draft.value, Localization.language)?.let { note ->
                    Text(
                        note,
                        style = MaterialTheme.typography.bodyLarge,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(top = 16.dp),
                    )
                }
            }
            Box(Modifier.semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite }) {
                AlertSuggestions.noLettersNote(draft.value, Localization.language)?.let { note ->
                    Text(
                        note,
                        style = MaterialTheme.typography.bodyLarge,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(top = 16.dp),
                    )
                }
            }
        }
        val suggestions = @Composable { modifier: Modifier ->
            for (word in AlertSuggestions.offeredNames(settings.spokenLanguage)) {
                val added = settings.keywordAlerts.any { it.isEnabled && HebrewText.normalize(it.phrase) == HebrewText.normalize(word) }
                val label = AlertSuggestions.label(word, Localization.language)
                val onTheList = tr("כבר ברשימה", "Already on the list")
                OutlinedButton(
                    onClick = {
                        onAddAlert(word)
                        sayAdded(label)
                    },
                    enabled = !added,
                    shape = MaterialTheme.shapes.extraLarge,
                    modifier = modifier.heightIn(min = 48.dp).semantics { if (added) stateDescription = onTheList },
                ) {
                    // A symbol, not "+" or "✓" in the text, which a screen
                    // reader spoke aloud and a braille display showed bare.
                    Icon(if (added) Icons.Rounded.Check else Icons.Rounded.Add, contentDescription = null, modifier = Modifier.size(ButtonDefaults.IconSize))
                    Spacer(Modifier.width(ButtonDefaults.IconSpacing))
                    Text(label, style = MaterialTheme.typography.labelLarge)
                }
            }
        }
        if (stacked) {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) { suggestions(Modifier.fillMaxWidth()) }
        } else {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) { suggestions(Modifier) }
        }
        AlertSuggestions.vibrationNote(settings.keywordAlerts, Localization.language, captionLanguage)?.let { Status("✓ $it", good = true) }
    }
}

/** The speech model for the phone's own engine: the list, the phone test and a recommended model already chosen. */
@Composable
private fun ModelPage(settings: AppSettings, models: PhoneModels, onKept: () -> Unit) {
    LaunchedEffect(Unit) { if (settings.phoneSpeedOn(Build.MODEL.orEmpty()) == null) models.runCheck(thenChooseBest = true) }
    val installed by models.installed.collectAsStateWithLifecycle()
    val partial by models.partial.collectAsStateWithLifecycle()
    val switching by models.switching.collectAsStateWithLifecycle()
    val chosen = PhoneModelCatalog.effective(settings.spokenLanguage, switching.fileOrNull ?: settings.phoneModel.file).file
    var resumes by remember { mutableIntStateOf(0) }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { resumes += 1 }
    val missing by produceState<Int?>(null, chosen, installed, partial, resumes) {
        value = withContext(Dispatchers.IO) { models.shortfallMegabytes(chosen) }
    }
    Page(Icons.Rounded.Speed, pageTitle(OnboardingPage.Model)) {
        Body(PhoneModelLanguage.modelPageIntro(settings.spokenLanguage, tr("אוזן כותבת את הכתוביות בעזרת מודל שפועל בתוך הטלפון. היא בודקת כמה הטלפון הזה מהיר ובוחרת מודל שמתאים לו. אפשר לבחור מודל אחר.", "Ozen writes the captions with a model that runs inside the phone. It tests how fast this phone is and chooses a model that suits it. You can pick another."), tr("אוזן כותבת את הכתוביות בעזרת מודל שפועל בתוך הטלפון.", "Ozen writes the captions with a model that runs inside the phone.")))
        PhoneModelPicker(settings, models, chooseBestAfterTest = true)
        if (OnboardingModelNote.showsWifiNote(chosen, installed, settings.allowCellularModelDownload)) {
            Body(tr("ההורדה דורשת Wi‑Fi. אפשר לאשר הורדה גם בחבילת הגלישה בהגדרות.", "The download needs Wi‑Fi. Downloads on mobile data can be allowed in Settings."), Modifier.testTag("model-page-wifi"))
        }
        missing?.let {
            Warning(
                tr("אין מספיק מקום בטלפון למודל הזה. צריך לפנות עוד %1.", "Not enough room on the phone for this model. %1 more needs to be freed up.", listOf(ByteSize.text(it * StorageSpaceGate.BYTES_PER_MEGABYTE))),
                Modifier.testTag("model-page-room").semantics { liveRegion = LiveRegionMode.Polite },
            )
        }
        PrimaryButton(
            PhoneModelLanguage.keepModelTitle(recommendedPhoneModel(settings.spokenLanguage, settings.gflopsOn(Build.MODEL.orEmpty()), models.totalMemoryBytes).variant, settings.spokenLanguage),
            onClick = {
                // During the phone test the test's pick is the recommended
                // model, as on the iPhone, where Keep is not counted as the
                // person's own pick.
                if (models.followTheTest()) {
                    onKept()
                } else {
                    val recommended = recommendedPhoneModel(settings.spokenLanguage, settings.gflopsOn(Build.MODEL.orEmpty()), models.totalMemoryBytes).file
                    models.choose(recommended, byHand = false)
                    if ((models.switching.value as? PhoneModelSwitch.NotEnoughRoom)?.file != recommended) onKept()
                }
            },
            modifier = Modifier.fillMaxWidth().testTag("model-page-keep"),
            icon = Icons.Rounded.Check,
        )
        Body(tr("אם מדלגים, המודל שנבחר נשאר. אפשר לשנות אותו בכל רגע בהגדרות.", "Skipping keeps the chosen model. You can change it anytime in Settings."))
    }
}

/** Before the microphone, as before the iPhone's engine page; Hebrew until she picks another. */
@Composable
private fun LanguagePage(chosen: UILanguage, onChoose: (UILanguage) -> Unit) {
    Page(Icons.Rounded.Translate, pageTitle(OnboardingPage.Language)) {
        SettingsGroup(modifier = Modifier.selectableGroup()) {
            for (language in UILanguage.entries) {
                item {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(min = 56.dp)
                            .selectable(selected = language == chosen, role = Role.RadioButton) { onChoose(language) }
                            .padding(horizontal = OzenSpacing.Page),
                    ) {
                        Text(
                            language.spokenName,
                            style = MaterialTheme.typography.bodyLarge,
                            fontWeight = if (language == chosen) FontWeight.Medium else FontWeight.Normal,
                            modifier = Modifier.weight(1f),
                        )
                        RadioButton(selected = language == chosen, onClick = null)
                    }
                }
            }
        }
        Body(tr("הכתוביות נכתבות בשפה הזו. אפשר לשנות אותה בכל רגע בהגדרות.", "The captions are written in this language. You can change it anytime in Settings."))
        // Picked here, Amharic would otherwise look as good as Hebrew until the captions showed otherwise.
        SpokenLanguageNote.text(chosen)?.let { note ->
            Text(
                note,
                style = MaterialTheme.typography.bodyLarge,
                color = MaterialTheme.colorScheme.error,
                textAlign = TextAlign.Center,
                modifier = Modifier.fillMaxWidth().semantics { liveRegion = LiveRegionMode.Polite },
            )
        }
    }
}

@Composable
private fun Page(icon: ImageVector, title: String, scrollsDownOn: String? = null, content: @Composable () -> Unit) = BoxWithConstraints {
    // A picture, not words: it stays one size at the phone's largest text,
    // and a smaller one on a short screen, where the page's button was
    // pushed out of sight below its text.
    val roomy = maxHeight >= 520.dp * LocalDensity.current.fontScale
    val scroll = rememberScrollState()
    // Only a change scrolls: a page shown again with its answers opens at
    // its top.
    var scrolledFor by remember { mutableStateOf(scrollsDownOn) }
    val still = ReducedMotion.isOn()
    LaunchedEffect(scrollsDownOn) {
        val arrived = scrollsDownOn != null && scrollsDownOn != scrolledFor
        scrolledFor = scrollsDownOn
        if (!arrived) return@LaunchedEffect
        withFrameNanos { }
        if (still) scroll.scrollTo(scroll.maxValue) else scroll.animateScrollTo(scroll.maxValue)
    }
    Column(
        modifier = Modifier.fillMaxSize().fadeWhenMoreBelow(scroll).verticalScroll(scroll).padding(horizontal = OzenSpacing.Page, vertical = if (roomy) 24.dp else 12.dp),
        verticalArrangement = Arrangement.spacedBy(if (roomy) 16.dp else 12.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        // The page's picture springs into place as the page arrives, unless
        // the phone asks for less motion.
        var arrived by remember { mutableStateOf(ReducedMotion.isOn()) }
        LaunchedEffect(Unit) { arrived = true }
        val pop by animateFloatAsState(if (arrived) 1f else 0.5f, spring(Spring.DampingRatioMediumBouncy, Spring.StiffnessLow), label = "page symbol")
        IconBadge(
            icon,
            size = if (roomy) 96.dp else 72.dp,
            modifier = Modifier
                .padding(top = if (roomy) 16.dp else 0.dp)
                .graphicsLayer {
                    scaleX = pop
                    scaleY = pop
                    alpha = ((pop - 0.5f) * 2f).coerceIn(0f, 1f)
                },
        )
        Text(
            title,
            style = MaterialTheme.typography.headlineMedium,
            fontWeight = FontWeight.Bold,
            textAlign = TextAlign.Center,
            modifier = Modifier.fillMaxWidth().padding(bottom = 8.dp).semantics { heading() },
        )
        Column(modifier = Modifier.widthIn(max = 400.dp).fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(16.dp)) { content() }
    }
}

@Composable
private fun Body(text: String, modifier: Modifier = Modifier) {
    Text(text, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurface, textAlign = TextAlign.Center, modifier = modifier.fillMaxWidth())
}

@Composable
private fun Point(icon: ImageVector, text: String) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(16.dp),
        modifier = Modifier.fillMaxWidth().padding(horizontal = OzenSpacing.Page, vertical = 12.dp),
    ) {
        IconBadge(icon)
        Text(text, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.weight(1f))
    }
}

@Composable
private fun Status(text: String, good: Boolean) {
    val scheme = MaterialTheme.colorScheme
    Surface(
        shape = MaterialTheme.shapes.medium,
        color = if (good) scheme.primaryContainer else scheme.errorContainer,
        contentColor = if (good) scheme.onPrimaryContainer else scheme.onErrorContainer,
        modifier = Modifier.fillMaxWidth(),
    ) {
        Text(text, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(16.dp))
    }
}

@Composable
private fun Dots(pager: PagerState, count: Int) {
    val still = ReducedMotion.isOn()
    Row(
        horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier.fillMaxWidth().padding(vertical = 8.dp).clearAndSetSemantics {
            contentDescription = tr("%1 מתוך %2", "%1 of %2", listOf("${pager.currentPage + 1}", "$count"))
        },
    ) {
        repeat(count) { page ->
            val current = page == pager.currentPage
            val colour = if (current) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outlineVariant
            val width by animateDpAsState(if (current) 24.dp else 8.dp, if (still) snap() else tween(200), label = "page dot")
            Box(Modifier.width(width).height(8.dp).background(colour, CircleShape))
        }
    }
}

@Composable
private fun Footer(pager: PagerState, count: Int, onSkip: () -> Unit, onFinish: () -> Unit) {
    val scope = rememberCoroutineScope()
    val focusManager = LocalFocusManager.current
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier.fillMaxWidth().padding(horizontal = OzenSpacing.Page, vertical = 16.dp),
    ) {
        if (pager.currentPage < count - 1) {
            SideBySideOrStacked(
                gap = 16.dp,
                start = {
                    // Bare text is too small a target beside Next, and a
                    // slip ends the walkthrough.
                    TextButton(onClick = onSkip, modifier = Modifier.heightIn(min = 48.dp)) {
                        Text(tr("דילוג", "Skip"), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                },
                end = {
                    PrimaryButton(
                        tr("הבא", "Next"),
                        onClick = {
                            // Let go of the name field first: focused, it
                            // pulled the pages back to itself mid-slide.
                            focusManager.clearFocus()
                            scope.launch { pager.animateScrollToPage(pager.currentPage + 1) }
                        },
                        modifier = Modifier.widthIn(min = 120.dp),
                    )
                },
            )
        } else {
            PrimaryButton(tr("התחלה", "Start"), onFinish, Modifier.fillMaxWidth(), icon = Icons.Rounded.PlayArrow)
        }
    }
}

/**
 * [start] at the start and [end] at the end, or, where the two don't fit
 * side by side, [end] across the page with [start] under it: German at the
 * phone's largest text squeezed "Weiter" beside "Überspringen" until it
 * broke in the middle of the word.
 */
@Composable
private fun SideBySideOrStacked(gap: Dp, start: @Composable () -> Unit, end: @Composable () -> Unit) {
    Layout(contents = listOf(start, end)) { (starts, ends), constraints ->
        val first = starts.single()
        val second = ends.single()
        val space = gap.roundToPx()
        val loose = constraints.copy(minWidth = 0)
        val wanted = first.maxIntrinsicWidth(Constraints.Infinity) + space + second.maxIntrinsicWidth(Constraints.Infinity)
        if (wanted <= constraints.maxWidth) {
            val a = first.measure(loose)
            val b = second.measure(loose)
            val height = maxOf(a.height, b.height)
            layout(constraints.maxWidth, height) {
                a.placeRelative(0, (height - a.height) / 2)
                b.placeRelative(constraints.maxWidth - b.width, (height - b.height) / 2)
            }
        } else {
            val b = second.measure(Constraints.fixedWidth(constraints.maxWidth))
            val a = first.measure(loose)
            layout(constraints.maxWidth, b.height + space + a.height) {
                b.placeRelative(0, 0)
                a.placeRelative((constraints.maxWidth - a.width) / 2, b.height + space)
            }
        }
    }
}

private fun pageTitle(page: OnboardingPage): String = when (page) {
    OnboardingPage.Welcome -> tr("אוזן", "Ozen")
    OnboardingPage.HowItWorks -> tr("איך זה עובד", "How it works")
    OnboardingPage.Language -> tr("באיזו שפה מדברים סביבכם?", "Which language do people around you speak?")
    OnboardingPage.Model -> tr("מודל הדיבור", "The speech model")
    OnboardingPage.Microphone -> tr("המיקרופון", "The microphone")
    OnboardingPage.Name -> tr("כשקוראים לכם", "When you’re called")
    OnboardingPage.Ready -> tr("הכול מוכן", "Ready")
}
