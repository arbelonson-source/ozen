package com.arbelonson.ozen

import android.media.AudioManager
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.arbelonson.ozen.core.SoundAlertPreferences
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.OzenSpacing

/**
 * What starting sounds-only for the night looks at, with the words of the
 * Night alerts screen: Ozen's own alerts for a dark screen, the phone's
 * battery rules, Do Not Disturb, and the Emergency channel being off or
 * silent. Listening starts whatever it finds.
 */
object NightStartCheck {
    /** Sounds only the person chose; the same listening held for a recording being turned into text is not a night start. */
    fun isNightStart(soundsOnly: Boolean, pausedForRecording: Boolean): Boolean = soundsOnly && !pausedForRecording

    /** Kept for the whole app: whether this night's check has run, whichever screen was open when sounds only began. */
    internal val latch = NightCheckLatch()

    enum class Problem { Battery, Sounds, OffInOzen, NotificationsOff, RegularNotificationsOff, EmergencyOff, EmergencySilent, EmergencyNoBuzz, DoNotDisturb, PhoneSilent, CheckRinger }

    internal fun ringerProblem(mode: Int?): Problem? = when (mode) {
        AudioManager.RINGER_MODE_NORMAL, AudioManager.RINGER_MODE_VIBRATE -> null
        AudioManager.RINGER_MODE_SILENT -> Problem.PhoneSilent
        else -> Problem.CheckRinger
    }

    fun problems(
        batteryExempt: Boolean,
        dndThrough: Boolean,
        alarmsAllowed: Boolean,
        alarmsPostable: Boolean,
        notificationsAllowed: Boolean = true,
        alarmsBuzz: Boolean = true,
        ozenAlerts: Boolean = true,
        ringerMode: Int? = AudioManager.RINGER_MODE_NORMAL,
        sounds: SoundAlertPreferences = SoundAlertPreferences(),
    ): List<Problem> = buildList {
        if (NightAlerts.warning(sounds) != null) add(Problem.Sounds)
        if (!batteryExempt) add(Problem.Battery)
        if (!ozenAlerts) {
            add(Problem.OffInOzen)
            return@buildList
        }
        if (!notificationsAllowed) {
            if (!alarmsPostable) {
                add(Problem.NotificationsOff)
                return@buildList
            }
            add(Problem.RegularNotificationsOff)
        }
        if (!alarmsAllowed) {
            add(if (alarmsPostable) Problem.EmergencySilent else Problem.EmergencyOff)
        } else {
            if (!alarmsBuzz) add(Problem.EmergencyNoBuzz)
            if (!dndThrough) add(Problem.DoNotDisturb)
            ringerProblem(ringerMode)?.let { add(it) }
        }
    }

    /** A dismissed set stays closed while it is unchanged or smaller. */
    fun toShow(found: List<Problem>, dismissed: Set<Problem>): List<Problem> =
        if (found.any { it !in dismissed }) found else emptyList()

    /** A closed problem that has since been fixed is forgotten, so it shows again if it comes back. */
    fun stillDismissed(dismissed: List<Problem>, found: List<Problem>): List<Problem> = dismissed.filter { it in found }

    private fun family(problem: Problem): Int = when (problem) {
        Problem.Battery -> 0
        Problem.Sounds -> 2
        else -> 1
    }

    /**
     * A card up while she fixes things in Settings: a fixed problem leaves it.
     * One that turns into another of the same kind (Emergency alerts off,
     * then silent, then Do Not Disturb) stays, in its new words.
     */
    fun stillOpen(shown: List<Problem>, found: List<Problem>): List<Problem> {
        val families = shown.map(::family).toSet()
        return found.filter { family(it) in families }
    }

    fun encode(list: Collection<Problem>): String = list.joinToString(",") { it.name }

    fun decode(text: String): List<Problem> = text.split(",").mapNotNull { name -> Problem.entries.firstOrNull { it.name == name } }

    fun title(): String = tr("לפני שהולכים לישון", "Before you sleep")

    fun check(context: android.content.Context): List<Problem> = problems(
        NightAlerts.batteryExempt(context),
        AlertNotifier.alarmsOverrideDoNotDisturb(context),
        AlertNotifier.alarmsAllowed(context),
        AlertNotifier.alarmsPostable(context),
        AlertNotifier.allowed(context),
        AlertNotifier.emergencyWarning(context, true, false) != EmergencyChannelNotice.Warning.NoBuzz,
        ozen(context).settings.current.value.notifyWhenInBackground,
        NightAlerts.ringerMode(context),
        ozen(context).settings.current.value.soundAlerts,
    )

    internal fun ozen(context: android.content.Context) = context.applicationContext as OzenApplication

    fun text(problem: Problem, phoneLabel: (String) -> String? = { null }, sounds: SoundAlertPreferences = SoundAlertPreferences()): String = when (problem) {
        Problem.Sounds -> NightAlerts.warning(sounds) ?: tr("צלילים בבית", "Sounds at home")
        Problem.Battery -> NightAlerts.batteryText(false, phoneLabel = phoneLabel)
        Problem.OffInOzen -> tr("האפשרות ״התראה בטלפון כשהמסך כבוי״ כבויה בהגדרות של אוזן, ולכן כשהמסך כבוי לא תופיע התראה בטלפון.", "“Alert on phone when the screen is off” is turned off in Ozen’s settings, so no alert will appear on the phone while the screen is off.")
        Problem.NotificationsOff -> tr("ההתראות של אוזן כבויות בהגדרות הטלפון, ולכן כשהמסך כבוי לא תופיע שום התראה בטלפון, גם לא על סכנה.", "Ozen’s notifications are turned off in the phone’s settings, so no alert will appear on the phone while the screen is off, not even for danger.")
        Problem.RegularNotificationsOff -> tr("ההתראות הרגילות של אוזן כבויות בהגדרות הטלפון, ולכן כשהמסך כבוי לא תופיע התראה רגילה בטלפון.", "Ozen’s regular notifications are turned off in the phone’s settings, so no regular alert will appear on the phone while the screen is off.")
        Problem.DoNotDisturb -> NightAlerts.dndText(false, alarmsAllowed = true, phoneLabel = phoneLabel)
        Problem.EmergencySilent -> NightAlerts.dndText(false, alarmsAllowed = false, phoneLabel = phoneLabel, alarmsSilent = true)
        Problem.EmergencyOff -> NightAlerts.dndText(false, alarmsAllowed = false, phoneLabel = phoneLabel)
        Problem.EmergencyNoBuzz -> EmergencyChannelNotice.detail(EmergencyChannelNotice.Warning.NoBuzz)
        Problem.PhoneSilent -> tr(
            "הטלפון במצב שקט. כשהמסך כבוי, ייתכן שהתראות חירום לא ישמיעו צליל ולא יורגש רטט. אפשר לעבור למצב רטט או צלצול בהגדרות הטלפון.",
            "Your phone is on silent. Emergency alerts may not sound or vibrate with the screen off. You can switch to vibrate or ring in your phone’s settings.",
        )
        Problem.CheckRinger -> tr(
            "לא ניתן לבדוק אם הטלפון במצב שקט. כדאי לוודא בהגדרות הטלפון שמצב רטט או צלצול מופעל.",
            "Ozen couldn’t check silent mode. Check that your phone is set to vibrate or ring.",
        )
    }
}

private fun List<NightStartCheck.Problem>.ringerWarning() =
    firstOrNull { it == NightStartCheck.Problem.PhoneSilent || it == NightStartCheck.Problem.CheckRinger }

@Composable
private fun AnnounceNightStart(shown: List<NightStartCheck.Problem>, text: String) {
    val context = LocalContext.current
    val latest by rememberUpdatedState(text)
    val ringer = shown.ringerWarning()
    var spoken by remember { mutableStateOf(shown) }
    LaunchedEffect(shown.isNotEmpty(), ringer) {
        val first = spoken.isEmpty()
        if (shown.isNotEmpty() && (first || (ringer != null && ringer !in spoken))) {
            AnnouncementHold.waitOut {
                val message = if (first || ringer == null) latest else NightStartCheck.text(ringer)
                ScreenReader.saidText(context, message)
            }
        }
        spoken = shown
    }
}

/** Checks when sounds-only starts or background alerts are switched off. Listening continues. */
@Composable
internal fun NightStartCard(soundsOnly: Boolean) {
    val context = LocalContext.current
    val settings = NightStartCheck.ozen(context).settings
    val current by settings.current.collectAsStateWithLifecycle()
    var shownText by rememberSaveable { mutableStateOf("") }
    var dismissedText by rememberSaveable { mutableStateOf("") }
    fun refresh() {
        val found = NightStartCheck.check(context)
        val addedMute = soundsOnly && NightStartCheck.latch.newlyMuted(settings.current.value.soundAlerts)
        val sounds = NightStartCheck.Problem.Sounds
        val dismissed = NightStartCheck.stillDismissed(NightStartCheck.decode(dismissedText), found)
            .filterNot { addedMute && it == sounds }
        dismissedText = NightStartCheck.encode(dismissed)
        val ringer = found.ringerWarning()
        val shown = NightStartCheck.decode(shownText)
        val next = when {
            !soundsOnly -> emptyList()
            NightStartCheck.latch.claim(settings.current.value.notifyWhenInBackground, ringer, found) -> NightStartCheck.toShow(found, dismissed.toSet())
            else -> NightStartCheck.stillOpen(if (addedMute) shown + sounds else shown, found)
        }
        shownText = NightStartCheck.encode(next)
    }
    NightAlertChecks(watchRinger = soundsOnly && current.notifyWhenInBackground, soundsOn = soundsOnly) { refresh() }
    LaunchedEffect(current.soundAlerts) { if (soundsOnly) refresh() }
    val shown = NightStartCheck.decode(shownText)
    val phoneLabel = remember(context) { { name: String -> SystemLabels.lookup(context, name) } }
    val texts = shown.map { NightStartCheck.text(it, phoneLabel, current.soundAlerts) }
    AnnounceNightStart(shown, (listOf(NightStartCheck.title()) + texts).joinToString(" "))
    ArrivingBanner(shown.takeIf { it.isNotEmpty() }) { problems ->
        NightStartCardBody(
            problems,
            phoneLabel,
            sounds = current.soundAlerts,
            open = { problem ->
                when (problem) {
                    NightStartCheck.Problem.PhoneSilent, NightStartCheck.Problem.CheckRinger -> Unit
                    NightStartCheck.Problem.Battery -> NightAlerts.openBatteryList(context)
                    NightStartCheck.Problem.Sounds -> {
                        val app = NightStartCheck.ozen(context)
                        app.captions.setSoundAlerts(NightAlerts.restore(settings.current.value.soundAlerts))
                        refresh()
                    }
                    NightStartCheck.Problem.OffInOzen -> {
                        settings.change { it.notifyWhenInBackground = true }
                        refresh()
                    }
                    NightStartCheck.Problem.NotificationsOff, NightStartCheck.Problem.RegularNotificationsOff -> openNotificationSettings(context)
                    else -> AlertNotifier.openAlarmSettings(context)
                }
            },
            onDismiss = {
                dismissedText = NightStartCheck.encode((NightStartCheck.decode(dismissedText) + problems).toSet())
                shownText = ""
            },
        )
    }
}

/** The card itself. Each button is named for the problem it fixes, so two Emergency buttons can be told apart by ear. */
@Composable
internal fun NightStartCardBody(
    problems: List<NightStartCheck.Problem>,
    phoneLabel: (String) -> String?,
    open: (NightStartCheck.Problem) -> Unit,
    onDismiss: () -> Unit,
    sounds: SoundAlertPreferences = SoundAlertPreferences(),
) {
    val colors = MaterialTheme.colorScheme
    Column(
        Modifier.fillMaxWidth().clip(MaterialTheme.shapes.large).background(colors.surfaceContainerHigh)
            .padding(OzenSpacing.Page).testTag("night-start-card"),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text(NightStartCheck.title(), style = MaterialTheme.typography.titleMedium, color = colors.onSurface, modifier = Modifier.semantics { heading() })
        problems.forEach { problem ->
            val text = NightStartCheck.text(problem, phoneLabel, sounds)
            Text(text, style = MaterialTheme.typography.bodyMedium, color = colors.onSurface)
            val label = when (problem) {
                NightStartCheck.Problem.PhoneSilent, NightStartCheck.Problem.CheckRinger -> return@forEach
                NightStartCheck.Problem.Battery -> tr("פתחו את הגדרות הסוללה", "Open the battery list")
                NightStartCheck.Problem.Sounds -> NightAlerts.turnOnLabel(sounds)
                NightStartCheck.Problem.OffInOzen -> tr("הפעלה", "Turn on")
                NightStartCheck.Problem.NotificationsOff, NightStartCheck.Problem.RegularNotificationsOff -> tr("פתיחת הגדרות הטלפון", "Open the phone’s settings")
                else -> tr("פתחו את הגדרות החירום", "Open the Emergency settings")
            }
            TextButton(onClick = { open(problem) }, modifier = Modifier.semantics { contentDescription = "$label: $text" }) { Text(label) }
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
            TextButton(onClick = onDismiss, modifier = Modifier.widthIn(min = OzenSpacing.MinTouch).testTag("night-start-dismiss")) {
                Text(tr("סגירה", "Close"))
            }
        }
    }
}
