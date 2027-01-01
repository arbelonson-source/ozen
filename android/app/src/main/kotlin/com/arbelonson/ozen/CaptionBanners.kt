package com.arbelonson.ozen

import android.provider.Settings
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.updateTransition
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.animation.slideInVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.layout.wrapContentSize
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.BatteryAlert
import androidx.compose.material.icons.rounded.BatteryChargingFull
import androidx.compose.material.icons.rounded.ChatBubble
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Hearing
import androidx.compose.material.icons.rounded.MicOff
import androidx.compose.material.icons.rounded.NotificationsActive
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material.icons.rounded.Sms
import androidx.compose.material.icons.rounded.Update
import androidx.compose.material.icons.rounded.VolumeOff
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material.icons.rounded.Speed
import androidx.compose.material.icons.rounded.Warning
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.core.AwayAlertsNotice
import com.arbelonson.ozen.core.BatteryWarning
import com.arbelonson.ozen.core.ByteSize
import com.arbelonson.ozen.core.CaptionLayout
import com.arbelonson.ozen.core.HebrewTime
import com.arbelonson.ozen.core.HelperContact
import com.arbelonson.ozen.core.HomeServerUpdateNotice
import com.arbelonson.ozen.core.KeywordPill
import com.arbelonson.ozen.core.PhoneModel
import com.arbelonson.ozen.core.PhoneModelSwitch
import com.arbelonson.ozen.core.PhoneSound
import com.arbelonson.ozen.core.RecentConversation
import com.arbelonson.ozen.core.SavingTroubleNotice
import com.arbelonson.ozen.core.CaptionProblemText
import com.arbelonson.ozen.core.StoppedCaptionsNotice
import com.arbelonson.ozen.core.TranscriptSessionSummary
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.DialogText
import com.arbelonson.ozen.ui.IconBadge
import com.arbelonson.ozen.ui.OzenSpacing
import com.arbelonson.ozen.ui.PrimaryButton
import com.arbelonson.ozen.ui.TonalButton
import kotlinx.coroutines.launch

/**
 * "Saving on the phone failed" over the captions, as on the iPhone, until
 * she taps it away; it comes back only once saving has worked and then
 * failed again. The iPhone's way to free space is left out of the words.
 */
/**
 * Where a problem marked from a caption line or from Diagnostics went.
 * Marked from a caption line, one large button sends the report to
 * whoever helps her through the phone's share sheet (built at the tap, its
 * journal read off the main thread); Diagnostics has its own Send report
 * first, so there the dialog only explains. A kept sound is sent from its
 * own row in Diagnostics.
 */
@Composable
internal fun ProblemMarkedDialog(keptSound: Boolean, keptCaptions: Boolean, report: (suspend () -> String)? = null, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var building by remember { mutableStateOf(false) }
    val send = {
        if (report != null && !building) {
            building = true
            scope.launch {
                try {
                    context.startActivity(reportSheet(report()))
                } finally {
                    building = false
                }
            }
        }
    }
    val hint = tr("פותח את אפשרויות השיתוף עם דוח האבחון", "Opens the share options with the diagnostics report")
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("הבעיה סומנה", "Problem marked")) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
                DialogText(ProblemNotes.marked(keptSound, keptCaptions), Modifier.weight(1f, fill = false))
                if (report != null) {
                    PrimaryButton(
                        tr("שליחה למי שעוזר לכם", "Send to whoever helps you"),
                        onClick = { send() },
                        icon = Icons.Rounded.Share,
                        enabled = !building,
                        modifier = Modifier.fillMaxWidth().semantics { onClick(label = hint) { send(); true } },
                    )
                }
            }
        },
        confirmButton = { TextButton(onClick = onDismiss) { Text(tr("אישור", "OK")) } },
    )
}

/**
 * "Saving failed", as the iPhone's, with its reason: a full phone, or
 * ([settingsUnreadable]) settings whose file can't be read right now. With
 * that reason alone ([onlyUnreadable]: no save has failed yet) the title
 * says the saved settings can't be read instead. Only the close button puts
 * it away: a tap on the screen is how the hidden buttons come back, and when
 * the whole card closed it, the warning was gone before the helper it names
 * had seen it. The whole card is one polite live
 * region, so TalkBack reads it again when its reason changes while it stays
 * up, as VoiceOver does on the iPhone.
 */
@Composable
internal fun SavingTroubleBanner(settingsUnreadable: Boolean, onlyUnreadable: Boolean, onDismiss: () -> Unit, wasReset: Boolean = false) {
    val title = SavingTroubleNotice.titleFor(onlyUnreadable, wasReset)
    val detail = SavingTroubleNotice.detailFor(settingsUnreadable, wasReset)
    NoticeBanner(
        Icons.Rounded.Warning,
        NoticeTone.Warning,
        title,
        detail,
        Modifier.politeAfterAlerts(noticeSpeech(title, detail), mergeDescendants = true),
    ) { BannerClose(tr("סגירה", "Close"), LocalContentColor.current, onDismiss) }
}

@Composable
internal fun CaptionSourceBanner(onChoose: () -> Unit) {
    NoticeBanner(
        Icons.Rounded.MicOff,
        NoticeTone.Warning,
        PhoneSound.chooseAgain,
        "",
        Modifier.clickable(onClickLabel = tr("בחירת מיקרופון", "Choose microphone"), role = Role.Button, onClick = onChoose)
            .politeAfterAlerts(PhoneSound.chooseAgain, mergeDescendants = true),
    )
}

/** The system ended the sharing of the phone's sound; the microphone is back, and the close button puts this away. */
@Composable
internal fun PhoneSoundStoppedBanner(onDismiss: () -> Unit) {
    NoticeBanner(
        Icons.Rounded.MicOff,
        NoticeTone.Warning,
        PhoneSound.stoppedNotice,
        "",
        Modifier.politeAfterAlerts(PhoneSound.stoppedNotice, mergeDescendants = true),
    ) { BannerClose(tr("סגירה", "Close"), LocalContentColor.current, onDismiss) }
}

/** The status line says to ask whoever set up the phone; this writes to them. It stays until the problem is gone. */
@Composable
internal fun HelperMessageButton(message: String) {
    val uris = LocalUriHandler.current
    TonalButton(
        HelperContact.buttonTitle(),
        // A phone with no messages app: the words on the status line still say what to do.
        onClick = { runCatching { uris.openUri(message) } },
        modifier = Modifier.fillMaxWidth().testTag("helper-message"),
        icon = Icons.Rounded.Sms,
    )
}

/** Asking them to repeat was spoken into a phone whose media volume is off or very low; the close button puts this away. */
@Composable
internal fun SilentRepeatBanner(notice: String, onDismiss: () -> Unit) {
    NoticeBanner(
        Icons.Rounded.VolumeOff,
        NoticeTone.Warning,
        notice,
        "",
        Modifier.politeAfterAlerts(notice, mergeDescendants = true).testTag("silent-repeat"),
    ) { BannerClose(tr("סגירה", "Close"), LocalContentColor.current, onDismiss) }
}

/** Sound alerts are on but the classifier can't be made to work. It stays up for as long as that lasts: a close button would let it be forgotten while a smoke alarm goes unheard. */
@Composable
internal fun SoundAlertsNotWorkingBanner(microphoneSilent: Boolean = false) {
    val title = StoppedCaptionsNotice.soundAlertsNotWorkingTitle()
    val detail = if (microphoneSilent) StoppedCaptionsNotice.soundAlertsMicrophoneSilentDetail() else StoppedCaptionsNotice.soundAlertsNotWorkingDetail()
    NoticeBanner(
        Icons.Rounded.Warning,
        NoticeTone.Emergency,
        title,
        detail,
        Modifier.politeAfterAlerts(noticeSpeech(title, detail), mergeDescendants = true),
    )
}

/** The phone refused to start listening while Ozen was in front; it stays until captions start again, which is the one thing she can do. */
@Composable
internal fun StartRefusedBanner() {
    val title = tr("הכתוביות נעצרו", "Captions stopped")
    val detail = CaptionProblemText.startRefused()
    NoticeBanner(
        Icons.Rounded.Warning,
        NoticeTone.Emergency,
        title,
        detail,
        Modifier.politeAfterAlerts(noticeSpeech(title, detail), mergeDescendants = true),
    )
}

@Composable
internal fun EmergencyChannelBanner(warning: EmergencyChannelNotice.Warning, onOpenSettings: () -> Unit) {
    ChannelNote("emergency", EmergencyChannelNotice.title(warning), onOpenSettings,
        tr("פתחו את הגדרות החירום", "Open the Emergency settings"), warning = warning)
}

@Composable
internal fun AwayAlertsBlockedBanner(onOpenSettings: () -> Unit) {
    ChannelNote("away", AwayAlertsNotice.title(), onOpenSettings)
}

private const val CLOSED_NOTES = "closedNotificationNotes"

internal fun openClosedNotes(context: android.content.Context) = PreferencesOpening.aside(context, CLOSED_NOTES, "away")

internal fun closedNotes(context: android.content.Context): android.content.SharedPreferences =
    (context.applicationContext as? OzenApplication)?.closedNotes?.preferences ?: context.getSharedPreferences(CLOSED_NOTES, 0)

internal fun clearChannelNote(context: android.content.Context, key: String) {
    val notes = closedNotes(context)
    ScreenReader.forgetSaid("channel-$key")
    if (notes.contains(key)) notes.edit().remove(key).apply()
}

@Composable
internal fun ChannelNote(
    key: String,
    title: String,
    open: () -> Unit,
    hint: String = tr("פתיחת הגדרות הטלפון", "Open the phone’s settings"),
    examples: String? = null,
    warning: EmergencyChannelNotice.Warning? = null,
) {
    val context = LocalContext.current
    val notes = remember(context) { closedNotes(context) }
    var closed by remember(key, warning) {
        mutableStateOf(if (warning == null) notes.getBoolean(key, false)
        else EmergencyChannelNotice.keepClosed(notes.all[key] as? String, warning))
    }
    if (closed) return
    val readerOn = ScreenReader.isOn(context)
    val announce = remember(key, readerOn, warning) { ScreenReader.claimLiveRegion("channel-$key", readerOn) }
    androidx.compose.material3.Surface(
        shape = MaterialTheme.shapes.medium,
        color = MaterialTheme.colorScheme.surfaceVariant,
        contentColor = MaterialTheme.colorScheme.onSurfaceVariant,
    ) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Column(
                Modifier.weight(1f)
                    .clickable(onClickLabel = hint, role = Role.Button, onClick = open)
                    // On the whole note: TalkBack doesn't take it from the text inside.
                    .semantics { heading() }
                    .politeAfterAlerts(title, mergeDescendants = true, announce = announce)
                    .heightIn(min = OzenSpacing.MinTouch)
                    .wrapContentHeight().padding(start = 12.dp),
            ) {
                Text(title, style = MaterialTheme.typography.bodyMedium)
                examples?.let { Text(it, style = MaterialTheme.typography.bodySmall) }
            }
            BannerClose(tr("סגירה", "Close"), LocalContentColor.current) {
                closed = true
                if (warning == null) notes.edit().putBoolean(key, true).apply()
                else notes.edit().putString(key, warning.name).apply()
            }
        }
    }
}

internal fun homeUpdateSaidKey(address: String) = "home-computer-out-of-date:$address"

/** The home computer runs an older Ozen than this app needs. Read out once, not at each reconnect; a tap opens how to update it, the close button puts it away. */
@Composable
internal fun HomeComputerOutOfDateBanner(address: String, onHelp: () -> Unit, onDismiss: () -> Unit, talkBack: Boolean = screenReaderOn()) {
    val context = LocalContext.current
    val spoken = HomeServerUpdateNotice.spoken()
    LaunchedEffect(address, talkBack) {
        AnnouncementHold.waitOut { ScreenReader.saidOnce(context, homeUpdateSaidKey(address), spoken) }
    }
    NoticeBanner(
        Icons.Rounded.Update,
        NoticeTone.Warning,
        HomeServerUpdateNotice.title(),
        HomeServerUpdateNotice.detail(),
        Modifier
            .clickable(onClickLabel = HomeServerUpdateNotice.helpButton(), role = Role.Button, onClick = onHelp)
            .semantics(mergeDescendants = true) {},
    ) { BannerClose(tr("סגירה", "Close"), LocalContentColor.current, onDismiss) }
}

/** "Battery at 19%", as the iPhone's: deeper red when the phone may shut down, the close button puts it away. */
@Composable
internal fun BatteryBanner(
    warning: BatteryWarning,
    onDismiss: () -> Unit,
    announce: Boolean = true,
    visible: Boolean = true,
) {
    val critical = warning is BatteryWarning.Critical
    val title = tr("הסוללה ב־%1%", "Battery at %1%", listOf("${warning.percent}"))
    val detail = if (critical) {
        tr("הטלפון עלול להיכבות באמצע השיחה. חברו אותו למטען.", "The phone might shut down mid-conversation. Plug in a charger.")
    } else {
        tr("כדאי לחבר את הטלפון למטען.", "Consider plugging in a charger.")
    }
    NoticeBanner(
        if (critical) Icons.Rounded.BatteryAlert else Icons.Rounded.BatteryChargingFull,
        if (critical) NoticeTone.Emergency else NoticeTone.Warning,
        title,
        detail,
        if (visible) {
            Modifier.politeAfterAlerts(
                noticeSpeech(title, detail),
                mergeDescendants = true,
                announce = announce,
                announcementKey = critical,
            )
        } else {
            Modifier.semantics(mergeDescendants = true) {}
        },
    ) { BannerClose(tr("סגירה", "Close"), LocalContentColor.current, onDismiss) }
}

/** As the iPhone's: a tap on the words opens the microphone picker, the close button only puts the notice away. */
@Composable
internal fun MicrophoneDropBanner(title: String, detail: String, onChooseMicrophone: () -> Unit, onDismiss: () -> Unit) {
    NoticeBanner(
        Icons.Rounded.MicOff,
        NoticeTone.Warning,
        title,
        detail,
        Modifier
            .clickable(onClickLabel = tr("בחירת מיקרופון", "Choose microphone"), role = Role.Button, onClick = onChooseMicrophone)
            .politeAfterAlerts(noticeSpeech(title, detail)),
    ) { BannerClose(tr("סגירה", "Close"), LocalContentColor.current, onDismiss) }
}

/** As the iPhone's card, for a phone whose walkthrough was skipped: the buzz for her name only works once the name is in. */
@Composable
internal fun NameAlertOffer(look: CaptionTheme, onOpen: () -> Unit, onDismiss: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val context = LocalContext.current
    val question = tr("שהטלפון ירטוט כשקוראים לכם?", "Have the phone buzz when someone calls your name?")
    val hint = tr("הקישו כדי לכתוב את השם שלכם", "Tap to write your name")
    LaunchedEffect(Unit) {
        AnnouncementHold.waitOut { ScreenReader.saidOnce(context, "name-alert-offer", "$question $hint") }
    }
    val putAway = { ScreenReader.forgetSaid("name-alert-offer"); onDismiss() }
    Row(
        verticalAlignment = Alignment.Top,
        modifier = Modifier.padding(top = 24.dp).fillMaxWidth().clip(MaterialTheme.shapes.large).background(colors.surfaceContainerHigh),
    ) {
        Column(Modifier.weight(1f).clickable(role = Role.Button, onClick = onOpen).padding(start = OzenSpacing.Page, top = OzenSpacing.Page, bottom = OzenSpacing.Unit, end = OzenSpacing.Unit)) {
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
                Icon(Icons.Rounded.NotificationsActive, contentDescription = null, tint = colors.primary, modifier = Modifier.size(24.dp))
                Text(question, color = colors.onSurface, style = MaterialTheme.typography.titleSmall)
            }
            Text(
                hint,
                color = colors.primary,
                style = MaterialTheme.typography.labelLarge,
                modifier = Modifier.align(Alignment.End).heightIn(min = OzenSpacing.MinTouch).wrapContentHeight(Alignment.CenterVertically),
            )
        }
        BannerClose(tr("לא עכשיו", "Not now"), colors.onSurfaceVariant, putAway)
    }
}

/** The running model kept falling behind the speech and a lighter one fits this phone; see `ModelFitWatch`. */
@Composable
internal fun LighterModelOffer(model: PhoneModel, waiting: Boolean, inUseBytes: Long?, onSwitch: () -> Unit, onDismiss: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val context = LocalContext.current
    val title = tr("הכתוביות התעכבו בטלפון הזה", "Captions ran late on this phone")
    LaunchedEffect(model.file) {
        AnnouncementHold.waitOut { ScreenReader.saidOnce(context, "lighter-model-offer-" + model.file, title) }
    }
    val putAway = { ScreenReader.forgetSaid("lighter-model-offer-" + model.file); onDismiss() }
    Row(
        verticalAlignment = Alignment.Top,
        modifier = Modifier.padding(top = 24.dp).fillMaxWidth().clip(MaterialTheme.shapes.large).background(colors.surfaceContainerHigh).testTag("model-fit-offer"),
    ) {
        Column(Modifier.weight(1f).padding(start = OzenSpacing.Page, top = OzenSpacing.Page, bottom = OzenSpacing.Unit, end = OzenSpacing.Unit)) {
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
                Icon(Icons.Rounded.Speed, contentDescription = null, tint = colors.primary, modifier = Modifier.size(24.dp))
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(title, color = colors.onSurface, style = MaterialTheme.typography.titleSmall)
                    Text(
                        tr("המודל ״\u2068%1\u2069״ (%2) קל יותר ועומד בקצב טוב יותר בטלפון הזה.", "%1 (%2) is lighter and keeps up better here.", listOf(model.displayName, ByteSize.text(model.bytes))),
                        color = colors.onSurfaceVariant,
                        style = MaterialTheme.typography.bodyMedium,
                    )
                }
            }
            ReplacedModelLine(inUseBytes)
            if (waiting) Text(
                tr("ממתינים ל־Wi‑Fi כדי להוריד. בהגדרות אפשר לאשר הורדה גם בחבילת הגלישה.", "Waiting for Wi‑Fi to download it. Downloads on mobile data can be allowed in Settings."),
                color = colors.onSurfaceVariant,
                style = MaterialTheme.typography.bodyMedium,
                modifier = Modifier.padding(top = 8.dp, bottom = OzenSpacing.Unit).testTag("model-fit-waiting"),
            ) else Text(
                tr("החלפה", "Switch"),
                color = colors.primary,
                style = MaterialTheme.typography.labelLarge,
                modifier = Modifier.align(Alignment.End).clickable(role = Role.Button, onClick = onSwitch).testTag("model-fit-switch").widthIn(min = OzenSpacing.MinTouch).heightIn(min = OzenSpacing.MinTouch).wrapContentSize(Alignment.Center),
            )
        }
        BannerClose(tr("לא עכשיו", "Not now"), colors.onSurfaceVariant, putAway)
    }
}

/** The app was ended while it set up the model, most likely for lack of memory; the captions wait for a tap instead of starting on their own. Base has no [lighter] model to offer: only another try. */
@Composable
internal fun ModelLoadCrashCard(model: PhoneModel, lighter: PhoneModel?, inUseBytes: Long?, switching: PhoneModelSwitch?, onSwitch: () -> Unit, onRetry: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val title = tr("אוזן נסגרה בזמן שהכינה את מודל הדיבור", "Ozen closed while setting up the speech model")
    val body = if (lighter == null) {
        tr(
            "ייתכן שאין בטלפון הזה מספיק זיכרון בשביל המודל ״\u2068%1\u2069״. סגירה של אפליקציות אחרות יכולה לעזור.",
            "This phone may not have enough memory for %1. Closing other apps can help.",
            listOf(model.displayName),
        )
    } else tr(
        "ייתכן שאין בטלפון הזה מספיק זיכרון בשביל המודל ״\u2068%1\u2069״. המודל ״\u2068%2\u2069״ (%3) קל יותר.",
        "This phone may not have enough memory for %1. %2 (%3) is lighter.",
        listOf(model.displayName, lighter.displayName, ByteSize.text(lighter.bytes)),
    )
    // Shown in place of captions that would have started by themselves, below
    // the empty screen's text: a screen reader hears why, as on the iPhone.
    val context = LocalContext.current
    LaunchedEffect(model.file) {
        AnnouncementHold.waitOut { ScreenReader.saidOnce(context, "model-load-crash-" + model.file, "$title. $body") }
    }
    Column(
        modifier = Modifier.padding(top = 24.dp).fillMaxWidth().clip(MaterialTheme.shapes.large).background(colors.surfaceContainerHigh)
            .padding(start = OzenSpacing.Page, top = OzenSpacing.Page, bottom = OzenSpacing.Unit, end = OzenSpacing.Page).testTag("model-load-crash"),
    ) {
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
            Icon(Icons.Rounded.Speed, contentDescription = null, tint = colors.primary, modifier = Modifier.size(24.dp))
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(title, color = colors.onSurface, style = MaterialTheme.typography.titleSmall, modifier = Modifier.semantics { heading() })
                Text(
                    body,
                    color = colors.onSurfaceVariant,
                    style = MaterialTheme.typography.bodyMedium,
                )
            }
        }
        if (lighter != null) ReplacedModelLine(inUseBytes)
        switching?.let { LoadCrashSwitchStatus(it) }
        if (lighter != null && switching is PhoneModelSwitch.Failed) ModelSwitchRetry(tr("הורדת ״\u2068%1\u2069״ שוב", "Download %1 again", listOf(lighter.displayName)), onSwitch)
        Row(horizontalArrangement = Arrangement.spacedBy(OzenSpacing.Page, Alignment.End), modifier = Modifier.fillMaxWidth()) {
            Text(
                tr("נסו שוב", "Try again"),
                color = colors.onSurfaceVariant,
                style = MaterialTheme.typography.labelLarge,
                modifier = Modifier.clickable(role = Role.Button, onClick = onRetry).testTag("model-load-crash-retry").widthIn(min = OzenSpacing.MinTouch).heightIn(min = OzenSpacing.MinTouch).wrapContentSize(Alignment.Center),
            )
            // While the lighter model downloads, or waits for a connection
            // it resumes on by itself, a second tap would do nothing.
            if (lighter != null && (switching == null || switching is PhoneModelSwitch.Idle || switching is PhoneModelSwitch.NotEnoughRoom)) Text(
                tr("החלפה", "Switch"),
                color = colors.primary,
                style = MaterialTheme.typography.labelLarge,
                modifier = Modifier.clickable(role = Role.Button, onClick = onSwitch).testTag("model-load-crash-switch").widthIn(min = OzenSpacing.MinTouch).heightIn(min = OzenSpacing.MinTouch).wrapContentSize(Alignment.Center),
            )
        }
    }
}

@Composable
internal fun ModelSwitchRetry(label: String = tr("נסו שוב", "Try again"), onRetry: () -> Unit) {
    Text(
        label,
        color = MaterialTheme.colorScheme.primary,
        style = MaterialTheme.typography.labelLarge,
        modifier = Modifier.padding(horizontal = OzenSpacing.Page).clickable(role = Role.Button, onClick = onRetry).testTag("model-switch-retry").widthIn(min = OzenSpacing.MinTouch).heightIn(min = OzenSpacing.MinTouch).wrapContentSize(Alignment.Center),
    )
}

/**
 * Where the switch to the lighter model stands, on the card itself: the
 * card once vanished on Switch, leaving an empty screen and, when the
 * download could not start, no notification either.
 */
@Composable
private fun LoadCrashSwitchStatus(switching: PhoneModelSwitch) {
    val text = when (switching) {
        PhoneModelSwitch.Idle -> null
        is PhoneModelSwitch.Downloading -> if (switching.checking) {
            tr("בודקים את הקובץ…", "Checking the file…")
        } else {
            tr("מורידים… %1%", "Downloading… %1%", listOf("${(switching.fraction * 100).toInt()}"))
        }
        is PhoneModelSwitch.NotEnoughRoom -> tr("אין מקום להורדה. צריך לפנות עוד %1 MB.", "There is no room to download it. Free up %1 MB more.", listOf("${switching.megabytes}"))
        is PhoneModelSwitch.TooLittleMemory -> CaptionProblemText.notEnoughMemory()
        is PhoneModelSwitch.WaitingForWiFi -> tr("ממתינים ל־Wi‑Fi כדי להוריד. בהגדרות אפשר לאשר הורדה גם בחבילת הגלישה.", "Waiting for Wi‑Fi to download it. Downloads on mobile data can be allowed in Settings.")
        is PhoneModelSwitch.Offline -> tr("אין חיבור לאינטרנט, ולכן אי אפשר להוריד.", "There is no internet connection to download it.")
        is PhoneModelSwitch.Retrying -> tr("ההורדה נעצרה. מנסים שוב אוטומטית.", "The download stopped. Trying again on its own.")
        is PhoneModelSwitch.Failed -> tr("הורדת המודל נכשלה. כדאי לבדוק את החיבור ולנסות שוב.", "The model download failed. Check the connection and try again.")
    } ?: return
    val context = LocalContext.current
    val latest by rememberUpdatedState(text)
    // A download's percentages are one state; another file, or more room to free, is news.
    val state = "${switching::class.java.name} ${switching.fileOrNull} ${if (switching is PhoneModelSwitch.Downloading) "" else text}"
    LaunchedEffect(state) {
        AnnouncementHold.waitOut { ScreenReader.saidOnChange(context, "model-load-crash-status", state, latest) }
    }
    Text(
        text,
        color = if (switching is PhoneModelSwitch.Downloading) MaterialTheme.colorScheme.onSurfaceVariant else cautionOrange(),
        style = MaterialTheme.typography.bodyMedium,
        modifier = Modifier.padding(top = 8.dp).testTag("model-load-crash-status"),
    )
}

/** Listening was cut off while the app was closed; she is told when and for how long, and the card goes with a tap. */
@Composable
internal fun ListeningCutCard(text: String, onDismiss: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val context = LocalContext.current
    LaunchedEffect(text) {
        AnnouncementHold.waitOut { ScreenReader.saidOnce(context, "listening-cut-$text", text) }
    }
    val close = { ScreenReader.forgetSaid("listening-cut-$text"); onDismiss() }
    Column(
        modifier = Modifier.padding(top = 24.dp).fillMaxWidth().clip(MaterialTheme.shapes.large).background(colors.surfaceContainerHigh)
            .padding(start = OzenSpacing.Page, top = OzenSpacing.Page, bottom = OzenSpacing.Unit, end = OzenSpacing.Page).testTag("listening-cut"),
    ) {
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
            Icon(Icons.Rounded.Speed, contentDescription = null, tint = colors.primary, modifier = Modifier.size(24.dp))
            Text(text, color = colors.onSurface, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.testTag("listening-cut-text"))
        }
        Text(
            tr("אישור", "OK"),
            color = colors.primary,
            style = MaterialTheme.typography.labelLarge,
            modifier = Modifier.align(Alignment.End).clickable(role = Role.Button, onClick = close).testTag("listening-cut-dismiss").widthIn(min = OzenSpacing.MinTouch).heightIn(min = OzenSpacing.MinTouch).wrapContentSize(Alignment.Center),
        )
    }
}

/** Said before the tap of a card that switches models: the one in use now is deleted once the new one is ready. */
@Composable
private fun ReplacedModelLine(bytes: Long?) {
    if (bytes == null) return
    Text(
        tr("אחרי ההחלפה, המודל שפועל עכשיו (%1) יימחק מהטלפון כדי לפנות מקום.", "The model in use now (%1) is then removed from the phone to free up space.", listOf(ByteSize.text(bytes))),
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        style = MaterialTheme.typography.bodyMedium,
        modifier = Modifier.padding(top = 8.dp).testTag("model-replaced-line"),
    )
}

/** The conversation the app closed in the middle of, a tap away, as on the iPhone. */
@Composable
internal fun RecentConversationCard(recent: TranscriptSessionSummary, look: CaptionTheme, languageCode: String, onOpen: () -> Unit, onDismiss: () -> Unit) {
    val minutes = RecentConversation.minutesAgo(recent, now = secondsNow())
    val context = LocalContext.current
    val title = tr("השיחה מ%1 נשמרה", "The conversation from %1 was saved", listOf(HebrewTime.minutesAgo(minutes)))
    LaunchedEffect(recent.id) {
        AnnouncementHold.waitOut { ScreenReader.saidOnce(context, "recent-conversation-" + recent.id, title) }
    }
    val putAway = { ScreenReader.forgetSaid("recent-conversation-" + recent.id); onDismiss() }
    Row(
        verticalAlignment = Alignment.Top,
        modifier = Modifier.padding(top = 8.dp).fillMaxWidth().clip(MaterialTheme.shapes.large).background(MaterialTheme.colorScheme.surfaceContainerHigh),
    ) {
        Row(
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            modifier = Modifier.weight(1f).clickable(role = Role.Button, onClick = onOpen).semantics { heading() }.padding(start = OzenSpacing.Page, top = OzenSpacing.Page, bottom = OzenSpacing.Page),
        ) {
            IconBadge(Icons.Rounded.ChatBubble)
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(title, color = MaterialTheme.colorScheme.onSurface, style = MaterialTheme.typography.titleSmall)
                Text(CaptionLayout.directed(recent.title ?: recent.preview, recent.languageCode(languageCode)), color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
                Text(tr("הקישו כדי לקרוא אותה", "Tap to read it"), color = MaterialTheme.colorScheme.primary, style = MaterialTheme.typography.labelLarge)
            }
        }
        BannerClose(tr("סגירה", "Close"), MaterialTheme.colorScheme.onSurfaceVariant, putAway)
    }
}

/**
 * "Said: grandma" at the top, as the iPhone's pill, with who said it when
 * the line's voice is known: five seconds, longer at the largest text sizes
 * (see `KeywordPill`). The screen reader reads it as it appears.
 */
@Composable
internal fun HeardPill(text: String, modifier: Modifier) {
    val colors = MaterialTheme.colorScheme
    Row(
        modifier = modifier.fillMaxWidth().clip(MaterialTheme.shapes.large).background(colors.surfaceContainerHigh).padding(horizontal = OzenSpacing.Page, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        IconBadge(Icons.Rounded.Hearing)
        Text(
            text,
            color = colors.onSurface,
            style = MaterialTheme.typography.titleMedium,
        )
    }
}

/**
 * A banner above the captions slides down into place and folds away again
 * as it goes, the lines moving with it rather than jumping. While it folds
 * away it keeps showing what it said.
 */
@Composable
internal fun <T : Any> ArrivingBanner(shown: T?, content: @Composable (T) -> Unit) {
    onScreenPartComposed?.invoke("banner")
    val kept = remember { arrayOfNulls<Any>(1) }
    if (shown != null) kept[0] = shown
    AnimatedVisibility(
        visible = shown != null,
        enter = bannerEnter,
        exit = bannerExit,
    ) {
        @Suppress("UNCHECKED_CAST")
        (kept[0] as T?)?.let { Box(Modifier.padding(bottom = 12.dp)) { content(it) } }
    }
}

private val bannerEnter = expandVertically(expandFrom = Alignment.Top) + slideInVertically { -it / 2 } + fadeIn()
private val bannerExit = shrinkVertically(shrinkTowards = Alignment.Top) + fadeOut()

@Composable
internal fun ArrivingMissedSounds(shown: List<MissedSound>, content: @Composable (MissedSound) -> Unit) {
    val change = updateTransition(shown, label = "Missed sounds")
    // Keep the closing banner in its own place until it finishes folding up.
    val items = if (shown.size < change.currentState.size) change.currentState + shown else shown + change.currentState
    for (missed in items.distinctBy { it.alert.id }) {
        key(missed.alert.id) {
            change.AnimatedVisibility(
                visible = { sounds -> sounds.any { it.alert.id == missed.alert.id } },
                enter = bannerEnter,
                exit = bannerExit,
            ) {
                Box(Modifier.padding(bottom = 12.dp)) { content(missed) }
            }
        }
    }
}

internal val PhoneModelSwitch.downloadingFile: String?
    get() = (this as? PhoneModelSwitch.Downloading)?.file
