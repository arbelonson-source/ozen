package com.arbelonson.ozen

import android.os.Build
import androidx.activity.compose.BackHandler
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.LinearOutSlowInEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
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
import androidx.compose.material.icons.rounded.Keyboard
import androidx.compose.material.icons.rounded.Mic
import androidx.compose.material.icons.rounded.MicOff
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
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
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
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.compositionLocalOf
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
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.InputMode
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalInputModeManager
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
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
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
import com.arbelonson.ozen.core.OnboardingReadiness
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
import com.arbelonson.ozen.ui.LocalOzenHighContrast
import com.arbelonson.ozen.ui.OzenColors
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

private val PageContentWidth = 400.dp
private val PageWidth = PageContentWidth + OzenSpacing.Page * 2
private val LocalPageActive = compositionLocalOf { true }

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
    onFontSize: (Double) -> Unit,
    shownAgain: Boolean = false,
) {
    val pages = OnboardingPlan.pages(settings.engine)
    val languagePage = pages.indexOf(OnboardingPage.Language)
    val namePage = pages.indexOf(OnboardingPage.Name)
    val pager = rememberPagerState(pageCount = { pages.size })
    val turning = rememberCoroutineScope()
    val focusManager = LocalFocusManager.current
    val input = LocalInputModeManager.current
    val advance = remember { FocusRequester() }
    val still = ReducedMotion.isOn()
    var finishing by remember { mutableStateOf(false) }
    // Let go of the name field before moving: a focused field can
    // pull the pager back to itself as the keyboard closes.
    fun turnTo(target: Int) {
        if (finishing || target !in pages.indices) return
        // In keyboard mode clearing focus puts it back on the first control in the pager.
        // Keep it on the button outside the pager so the old page is not brought back into view.
        if (input.inputMode == InputMode.Keyboard) advance.requestFocus() else focusManager.clearFocus()
        turning.launch {
            if (still) pager.scrollToPage(target) else pager.animateScrollToPage(target)
        }
    }
    // The iPhone's pages swipe back to the one before; Back does the same
    // here, and only on the first page leaves the app.
    BackHandler(enabled = pager.currentPage > 0 || finishing) {
        turnTo(pager.currentPage - 1)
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
    val phoneCheck by phoneModels.check.collectAsStateWithLifecycle()
    val installed by phoneModels.installed.collectAsStateWithLifecycle()
    val needsDownload = OnboardingPlan.showsDownloadNote(settings.engine, settings.phoneModel.file, installed)
    val readiness = OnboardingPlan.readiness(microphone, needsDownload, checking = phoneCheck is PhoneCheckState.Running && OnboardingPlan.runsPhoneTest(settings.engine))
    val latestSettings by rememberUpdatedState(settings)
    val finishNow by rememberUpdatedState(onFinish)
    val finish = {
        if (!finishing) {
            finishing = true
            focusManager.clearFocus()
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
    var pickedLanguage by rememberSaveable { mutableStateOf(false) }
    // A saved phone check marks a walkthrough that ran before; the engines
    // with no check are covered by [shownAgain].
    val followAppLanguageOnSkip = {
        latestSettings.spokenLanguageOnSkip(
            StartCaptionsRequest.phoneLanguages(),
            pickedByHand = pickedLanguage,
            pastTheQuestion = pager.currentPage > languagePage,
            ranBefore = shownAgain || latestSettings.phoneSpeed != null,
        )?.let(onSpokenLanguage)
    }
    // A name typed and then "Next" or a swipe instead of "Add" was dropped
    // on the iPhone, and the name alert never came.
    LaunchedEffect(pager) {
        snapshotFlow { pager.currentPage }.collect { if (it != namePage) addDraft() }
    }
    // As on the iPhone, a screen reader hears which page a turn landed on:
    // the focus stays on Next, so nothing else says the page changed.
    val context = LocalContext.current
    val lastPageTitle by rememberUpdatedState(summaryTitle(readiness))
    LaunchedEffect(pager, pages) {
        snapshotFlow { pager.settledPage }.drop(1).collect { page ->
            if (ScreenReader.isOn(context) && page in pages.indices) {
                val title = if (pages[page] == OnboardingPage.Ready) lastPageTitle else pageTitle(pages[page])
                ScreenReader.announce(context, tr("עמוד %1 מתוך %2: %3", "Page %1 of %2: %3", listOf("${page + 1}", "${pages.size}", title)))
            }
        }
    }
    Surface(modifier = Modifier.fillMaxSize()) {
        Column(modifier = Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing), horizontalAlignment = Alignment.CenterHorizontally) {
            HorizontalPager(state = pager, userScrollEnabled = !finishing, modifier = Modifier.weight(1f)) { page ->
                CompositionLocalProvider(LocalPageActive provides (page == pager.currentPage)) {
                    when (pages[page]) {
                        OnboardingPage.Welcome -> Page(null, pageTitle(OnboardingPage.Welcome), fadeHeight = 24.dp) {
                            Text(
                                tr("כתוביות בזמן אמת לכל שיחה.", "Live captions for conversation."),
                                style = MaterialTheme.typography.titleLarge.copy(lineBreak = LineBreak.Heading),
                                color = MaterialTheme.colorScheme.primary,
                                fontWeight = FontWeight.SemiBold,
                                textAlign = TextAlign.Center,
                                modifier = Modifier.fillMaxWidth(),
                            )
                            CaptionSizeControl(settings.display, onFontSize)
                            Column(verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit)) {
                                Body(tr("מה שאומרים לידכם מופיע על המסך באותיות גדולות, תוך כדי הדיבור.", "What’s said near you appears on the screen, in large letters, as it’s spoken."))
                                if (settings.engine == TranscriptionEngineKind.HomeServer) {
                                    Body(tr("הקול נשלח רק למחשב של המשפחה בבית, ורק בזמן שהכתוביות פועלות.", "The audio goes only to the family’s computer at home, and only while captions are on."))
                                } else if (!settings.audioLeavesPhone) {
                                    Body(tr("כברירת מחדל, הכול קורה בתוך הטלפון.", "By default it all happens on the phone."))
                                }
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
                        OnboardingPage.Language -> LanguagePage(settings.spokenLanguage) {
                            pickedLanguage = true
                            onSpokenLanguage(it)
                        }
                        OnboardingPage.Model -> ModelPage(settings, phoneModels) { turnTo(page + 1) }
                        OnboardingPage.Microphone -> MicrophonePage(settings, microphone, notifications, microphoneCanAskAgain, onApproveMicrophone, onApproveNotifications, onOpenPhoneSettings, onOpenNotificationSettings)
                        OnboardingPage.Name -> NamePage(settings, nameDraft, addDraft, onAddAlert)
                        OnboardingPage.Ready -> SummaryPage(settings, readiness, needsDownload, microphone, microphoneCanAskAgain, onApproveMicrophone, onOpenPhoneSettings)
                    }
                }
            }
            (phoneCheck as? PhoneCheckState.Running)?.takeIf { finishing }?.let { running ->
                Column(
                    verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit),
                    modifier = Modifier.widthIn(max = PageWidth).fillMaxWidth().padding(horizontal = OzenSpacing.Page),
                ) {
                    LinearProgressIndicator(progress = { running.fraction }, modifier = Modifier.fillMaxWidth())
                    Text(
                        tr("בודקים את הטלפון… %1%", "Testing this phone… %1%", listOf("${(running.fraction * 100).toInt()}")),
                        style = MaterialTheme.typography.bodyMedium,
                        modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
                    )
                }
            }
            PageProgress(pager, pages.size)
            Footer(
                pager,
                pages.size,
                enabled = !finishing,
                advance = advance,
                microphoneDenied = microphone == false,
                onNext = { turnTo(pager.currentPage + 1) },
                // On a phone in another language, Skip before the language
                // page goes to it: the spoken language starts as Hebrew, and
                // someone who skipped from the first page got their English
                // or Arabic conversation as Hebrew-letter nonsense, after the
                // Hebrew model downloaded. From that page on, Skip finishes.
                onSkip = {
                    val toTheQuestion = pager.currentPage < languagePage && Localization.language != settings.spokenLanguage
                    if (!finishing) followAppLanguageOnSkip()
                    if (toTheQuestion) turnTo(languagePage) else finish()
                },
                onFinish = { finish() },
            )
        }
    }
}

private fun summaryTitle(readiness: OnboardingReadiness): String = when (readiness) {
    OnboardingReadiness.MicrophoneDenied -> tr("אין גישה למיקרופון", "No microphone access")
    OnboardingReadiness.Pending -> tr("כמעט מוכנים", "Almost ready")
    OnboardingReadiness.Ready -> pageTitle(OnboardingPage.Ready)
}

@Composable
private fun SummaryPage(
    settings: AppSettings,
    readiness: OnboardingReadiness,
    needsDownload: Boolean,
    microphone: Boolean?,
    canAskAgain: Boolean,
    onApproveMicrophone: () -> Unit,
    onOpenPhoneSettings: () -> Unit,
) {
    val symbol = when (readiness) {
        OnboardingReadiness.MicrophoneDenied -> Icons.Rounded.MicOff
        OnboardingReadiness.Pending -> Icons.Rounded.Forum
        OnboardingReadiness.Ready -> Icons.Rounded.CheckCircle
    }
    // A second refusal replaces Approve with Settings without changing the page title.
    val shown = microphone?.let { MicrophoneAsk.next(granted = it, canAskAgain = canAskAgain) }
    if (LocalPageActive.current) {
        val context = LocalContext.current
        var heard by remember { mutableStateOf(shown) }
        LaunchedEffect(shown) {
            val before = heard
            heard = shown
            if (before == shown || !ScreenReader.isOn(context)) return@LaunchedEffect
            if (shown == MicrophoneAsk.Granted) {
                ScreenReader.announce(context, WalkthroughAnswers.microphoneApproved())
            } else {
                WalkthroughAnswers.said(before to null, shown to null).forEach { ScreenReader.announce(context, it) }
            }
        }
    }
    Page(symbol, summaryTitle(readiness)) {
        if (shown != MicrophoneAsk.Granted) {
            val action = Modifier.fillMaxWidth().testTag("onboarding-summary-microphone")
            if (shown == MicrophoneAsk.OpenSettings) {
                Body(WalkthroughAnswers.blockedDetail())
                TonalButton(tr("פתיחת הגדרות הטלפון", "Open phone settings"), onOpenPhoneSettings, action, icon = Icons.Rounded.Settings)
            } else {
                Body(tr("כדי להציג כתוביות לשיחה, אוזן צריכה להאזין דרך המיקרופון.", "To caption the conversation, Ozen needs to listen through the microphone."))
                TonalButton(tr("לאשר את המיקרופון", "Approve the microphone"), onApproveMicrophone, action, icon = Icons.Rounded.Mic)
            }
        }
        SettingsGroup(dividerInset = 60.dp) {
            item { SummaryRow(Icons.Rounded.Translate, tr("שפת הדיבור", "Spoken language"), settings.spokenLanguage.spokenName) }
            if (settings.engine.firstRunNote == FirstRunNote.ModelDownload) {
                item {
                    val model = settings.phoneModel
                    SummaryRow(
                        Icons.Rounded.Speed,
                        tr("מודל הדיבור", "The speech model"),
                        model.displayName,
                        if (needsDownload) tr("הורדה של %1", "Download of %1", listOf(ByteSize.text(model.bytes))) else tr("כבר בטלפון", "Already on the phone"),
                        downloadOnStart = needsDownload,
                    )
                }
            }
            if (microphone == true) {
                item { SummaryRow(Icons.Rounded.Mic, tr("מיקרופון", "Microphone"), WalkthroughAnswers.microphoneApproved()) }
            }
        }
        if (needsDownload) {
            Body(tr("זה עשוי לקחת כמה דקות", "It can take a few minutes") + " · " + tr("השאירו את האפליקציה פתוחה", "Leave the app open"))
            if (!settings.allowCellularModelDownload) {
                Body(tr("ההורדה דורשת Wi‑Fi. אפשר לאשר הורדה גם בחבילת הגלישה בהגדרות.", "The download needs Wi‑Fi. Downloads on mobile data can be allowed in Settings."))
            }
        } else if (settings.engine.firstRunNote == FirstRunNote.HomeComputer) {
            Body(tr("התחברתם בעזרת הקוד שסרקתם. הכתוביות מגיעות מהמחשב בבית.", "Connected with the code you scanned. Captions come from the computer at home."))
        }
    }
}

@Composable
private fun SummaryRow(icon: ImageVector, label: String, value: String, detail: String? = null, downloadOnStart: Boolean = false) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(16.dp),
        modifier = Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}.padding(horizontal = OzenSpacing.Page, vertical = 12.dp),
    ) {
        Icon(icon, contentDescription = null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(28.dp))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(label, style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
            Text(value, style = MaterialTheme.typography.titleMedium)
            if (detail != null) Text(detail, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            if (downloadOnStart) Text(tr("נבחר · יירד כשהכתוביות יופעלו", "Selected · downloads when captions start"), style = MaterialTheme.typography.bodyMedium)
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
    val active = LocalPageActive.current
    var heard by remember { mutableStateOf(shown to notifications) }
    LaunchedEffect(shown, notifications, active) {
        val before = heard
        heard = shown to notifications
        if (active && ScreenReader.isOn(context)) {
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
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun NameAlertForm(settings: AppSettings, draft: MutableState<String>, addDraft: () -> Unit, onAddAlert: (String) -> Unit) {
    val fontScale = LocalDensity.current.fontScale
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
            keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, imeAction = ImeAction.Done),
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
            // A narrow window can squeeze the name down to a few letters
            // beside a translated Add even at ordinary text sizes.
            BoxWithConstraints(Modifier.fillMaxWidth()) {
                if (fontScale > LARGEST_ORDINARY_FONT_SCALE || maxWidth < 272.dp * fontScale) {
                    Column(verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit)) {
                        field(Modifier.fillMaxWidth())
                        add(Modifier.fillMaxWidth())
                    }
                } else {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(OzenSpacing.Unit)) {
                        field(Modifier.weight(1f))
                        add(Modifier)
                    }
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
        FlowRow(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(OzenSpacing.Unit),
            verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit),
        ) {
            suggestions(if (fontScale > LARGEST_ORDINARY_FONT_SCALE) Modifier.fillMaxWidth() else Modifier)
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
    val note = SpokenLanguageNote.text(chosen)
    val still = ReducedMotion.isOn()
    val selection = remember { BringIntoViewRequester() }
    // Include the bottom fade in the requested area so it can't obscure the warning.
    val fade = with(LocalDensity.current) { DefaultScrollFade.toPx() }
    var warningBounds by remember(chosen) { mutableStateOf<Rect?>(null) }
    var previous by remember { mutableStateOf(chosen) }
    LaunchedEffect(chosen, warningBounds) {
        if (previous == chosen) return@LaunchedEffect
        if (note != null) selection.bringIntoView(warningBounds ?: return@LaunchedEffect)
        previous = chosen
    }
    Page(Icons.Rounded.Translate, pageTitle(OnboardingPage.Language)) {
        SettingsGroup(modifier = Modifier.selectableGroup()) {
            for (language in UILanguage.entries) {
                item {
                    val selected = language == chosen
                    val scheme = MaterialTheme.colorScheme
                    val background by animateColorAsState(
                        targetValue = if (selected) scheme.primaryContainer else scheme.surfaceContainer,
                        animationSpec = if (still) snap() else tween(220),
                        label = "language selection",
                    )
                    val showWarning = selected && note != null
                    val reveal = if (showWarning) {
                        Modifier.bringIntoViewRequester(selection).onSizeChanged {
                            warningBounds = Rect(0f, 0f, it.width.toFloat(), it.height + fade)
                        }
                    } else Modifier
                    Column(reveal) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(OzenSpacing.Unit),
                            modifier = Modifier
                                .fillMaxWidth()
                                .heightIn(min = 56.dp)
                                .background(background)
                                .selectable(selected = selected, role = Role.RadioButton) { onChoose(language) }
                                .padding(horizontal = OzenSpacing.Page, vertical = OzenSpacing.Unit),
                        ) {
                            Text(
                                language.spokenName,
                                style = MaterialTheme.typography.bodyLarge,
                                color = if (selected) scheme.onPrimaryContainer else scheme.onSurface,
                                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                                modifier = Modifier.weight(1f),
                            )
                            RadioButton(selected = selected, onClick = null)
                        }
                        if (selected && note != null) {
                            Text(
                                note,
                                style = MaterialTheme.typography.bodyLarge,
                                color = scheme.onErrorContainer,
                                modifier = Modifier.fillMaxWidth().background(scheme.errorContainer)
                                    .padding(OzenSpacing.Page).semantics { liveRegion = LiveRegionMode.Polite },
                            )
                        }
                    }
                }
            }
        }
        Body(tr("הכתוביות נכתבות בשפה הזו. אפשר לשנות אותה בכל רגע בהגדרות.", "The captions are written in this language. You can change it anytime in Settings."))
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Page(
    icon: ImageVector?,
    title: String,
    scrollsDownOn: String? = null,
    fadeHeight: Dp = DefaultScrollFade,
    content: @Composable () -> Unit,
) = BoxWithConstraints {
    val roomy = maxWidth >= 232.dp && maxHeight >= 540.dp * LocalDensity.current.fontScale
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
        modifier = Modifier.fillMaxSize().fadeWhenMoreBelow(scroll, fadeHeight).verticalScroll(scroll).padding(horizontal = OzenSpacing.Page, vertical = if (roomy) 24.dp else 12.dp),
        verticalArrangement = Arrangement.spacedBy(if (roomy) 16.dp else 12.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        // Share the first line on a short screen, letting longer titles
        // move below the symbol with the full width available.
        FlowRow(
            modifier = Modifier.widthIn(max = PageContentWidth).fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterHorizontally),
            verticalArrangement = Arrangement.spacedBy(if (roomy) 12.dp else OzenSpacing.Unit),
            maxItemsInEachRow = if (roomy) 1 else 2,
        ) {
            StepIllustration(icon, roomy, Modifier.align(Alignment.CenterVertically))
            Text(
                title,
                style = MaterialTheme.typography.headlineMedium.copy(lineBreak = LineBreak.Heading),
                fontWeight = FontWeight.Bold,
                textAlign = TextAlign.Center,
                modifier = Modifier.align(Alignment.CenterVertically).semantics { heading() },
            )
        }
        Column(modifier = Modifier.widthIn(max = PageContentWidth).fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(16.dp)) { content() }
    }
}

private val WaveHeights = intArrayOf(10, 24, 40, 18, 30, 8)
private val BadgeSettle = CubicBezierEasing(0.22f, 1.35f, 0.43f, 1f)

@Composable
private fun StepIllustration(icon: ImageVector?, roomy: Boolean, modifier: Modifier) {
    val active = LocalPageActive.current
    val still = ReducedMotion.isOn()
    // Adjacent pages are composed before they arrive. Wait for the turn,
    // then run once and leave the illustration still while people read.
    var arrived by remember(icon) { mutableStateOf(false) }
    LaunchedEffect(active, icon) { if (active) arrived = true }
    val phase by animateFloatAsState(
        targetValue = if (arrived || still) 1f else 0f,
        animationSpec = if (still) snap() else tween(460, easing = LinearEasing),
        label = "setup illustration",
    )
    val scheme = MaterialTheme.colorScheme
    val contrast = LocalOzenHighContrast.current
    val ink = if (contrast) scheme.surface else Color(0xFFFFF8E6)
    val waves = icon == null
    val diameter = when {
        !roomy -> 48.dp
        waves -> 80.dp
        else -> 64.dp
    }
    val badge = if (contrast) {
        Modifier.background(scheme.onSurface, CircleShape)
    } else {
        val wash = remember { Brush.linearGradient(listOf(OzenColors.Light.tertiary, OzenColors.Light.primary)) }
        Modifier.shadow(4.dp, CircleShape, clip = false).background(wash, CircleShape)
    }
    Box(
        modifier = modifier.size(if (waves) diameter * 2.5f else diameter, diameter).drawBehind {
            if (!waves || size.width < size.height * 2.4f) return@drawBehind
            val elapsed = phase * 460f
            val unit = size.height / 80f
            WaveHeights.forEachIndexed { index, height ->
                val reveal = ((elapsed - 35f * index) / 285f).coerceIn(0f, 1f)
                val half = (height - 4) * unit * 0.5f * BadgeSettle.transform(reveal)
                val distance = (54 + 8 * index) * unit
                val opacity = if (contrast) 1f else (1f - 0.13f * index) * LinearOutSlowInEasing.transform(reveal)
                for (side in -1..1 step 2) {
                    val x = center.x + side * distance
                    drawLine(
                        color = if (contrast) scheme.onSurface else if (side < 0) scheme.tertiary else scheme.primary,
                        start = Offset(x, center.y - half),
                        end = Offset(x, center.y + half),
                        strokeWidth = 4f * unit,
                        cap = StrokeCap.Round,
                        alpha = opacity,
                    )
                }
            }
        },
        contentAlignment = Alignment.Center,
    ) {
        Box(
            modifier = Modifier.size(diameter)
                .graphicsLayer {
                    val scale = 0.78f + 0.22f * BadgeSettle.transform(phase)
                    scaleX = scale
                    scaleY = scale
                }
                .then(badge),
            contentAlignment = Alignment.Center,
        ) {
            if (icon == null) {
                OzenMark(if (contrast) ink else Color(0xFFFFCA28), ink) { phase }
            } else {
                Icon(icon, contentDescription = null, tint = ink, modifier = Modifier.size(diameter * 0.55f))
            }
        }
    }
}

// The mark from docs/assets/icon.svg, with the two caption strokes drawn in.
@Composable
private fun OzenMark(gold: Color, ink: Color, phase: () -> Float) {
    val ear = remember {
        Path().apply {
            moveTo(352f, 470f)
            cubicTo(352f, 330f, 430f, 236f, 530f, 236f)
            cubicTo(640f, 236f, 700f, 322f, 700f, 420f)
            cubicTo(700f, 520f, 640f, 560f, 610f, 620f)
            cubicTo(585f, 670f, 590f, 760f, 500f, 778f)
            cubicTo(440f, 790f, 400f, 760f, 386f, 720f)
        }
    }
    Canvas(Modifier.fillMaxSize()) {
        val elapsed = phase() * 460f
        scale(size.minDimension / 1024f, pivot = Offset.Zero) {
            drawPath(ear, gold, style = Stroke(66f, cap = StrokeCap.Round, join = StrokeJoin.Round))
            val top = LinearOutSlowInEasing.transform(((elapsed - 220f) / 160f).coerceIn(0f, 1f))
            val bottom = LinearOutSlowInEasing.transform(((elapsed - 260f) / 160f).coerceIn(0f, 1f))
            drawLine(ink, Offset(468f, 410f), Offset(468f + top * 132f, 410f), 48f, StrokeCap.Round, alpha = top)
            drawLine(ink, Offset(468f, 512f), Offset(468f + bottom * 88f, 512f), 48f, StrokeCap.Round, alpha = bottom)
        }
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
private fun PageProgress(pager: PagerState, count: Int) {
    val still = ReducedMotion.isOn()
    val position = tr("%1 מתוך %2", "%1 of %2", listOf("${pager.currentPage + 1}", "$count"))
    Row(
        horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier.fillMaxWidth().padding(vertical = 2.dp).clearAndSetSemantics { contentDescription = position },
    ) {
        Text(
            position,
            style = MaterialTheme.typography.labelLarge,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.weight(1f, fill = false).padding(end = 4.dp),
        )
        repeat(count) { page ->
            val current = page == pager.currentPage
            val colour = if (current) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outline
            val width by animateDpAsState(if (current) 24.dp else 8.dp, if (still) snap() else tween(200), label = "page dot")
            Box(Modifier.width(width).height(8.dp).background(colour, CircleShape))
        }
    }
}

@Composable
private fun Footer(pager: PagerState, count: Int, enabled: Boolean, advance: FocusRequester, microphoneDenied: Boolean, onNext: () -> Unit, onSkip: () -> Unit, onFinish: () -> Unit) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier.widthIn(max = PageWidth).fillMaxWidth().padding(horizontal = OzenSpacing.Page, vertical = OzenSpacing.Unit),
    ) {
        if (pager.currentPage < count - 1) {
            SideBySideOrStacked(
                gap = 16.dp,
                start = {
                    // Bare text is too small a target beside Next, and a
                    // slip ends the walkthrough.
                    TextButton(onClick = onSkip, enabled = enabled, modifier = Modifier.widthIn(min = 80.dp).heightIn(min = 56.dp)) {
                        Text(tr("דילוג", "Skip"), style = MaterialTheme.typography.labelLarge, color = if (enabled) MaterialTheme.colorScheme.onSurfaceVariant else androidx.compose.material3.LocalContentColor.current)
                    }
                },
                end = {
                    PrimaryButton(
                        tr("הבא", "Next"),
                        onClick = onNext,
                        enabled = enabled,
                        modifier = Modifier.focusRequester(advance).widthIn(min = 120.dp),
                    )
                },
            )
        } else {
            PrimaryButton(
                if (microphoneDenied) tr("סיום", "Done") else tr("התחלה", "Start"),
                onFinish,
                Modifier.focusRequester(advance).fillMaxWidth(),
                icon = if (microphoneDenied) Icons.Rounded.Check else Icons.Rounded.PlayArrow,
                enabled = enabled,
            )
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
            val b = second.measure(Constraints.fixedWidth(constraints.maxWidth - a.width - space))
            val height = maxOf(a.height, b.height)
            layout(constraints.maxWidth, height) {
                a.placeRelative(0, (height - a.height) / 2)
                b.placeRelative(a.width + space, (height - b.height) / 2)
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
