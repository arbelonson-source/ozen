package com.arbelonson.ozen

import android.os.Build
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.ErrorOutline
import androidx.compose.material.icons.rounded.Info
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.isTraversalGroup
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.core.BackgroundAlertPolicy
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.OzenSpacing
import com.arbelonson.ozen.ui.SettingsGroup

/**
 * What has to hold for an alert to come in the night: Sounds at home on and
 * Ozen left listening, then what the phone itself can do to stop it: its
 * battery rules, its maker's battery manager, Do Not Disturb, and silent
 * mode. An app can't change the phone's rules for itself, so each is checked
 * where it can be, said plainly, and led to the phone's own page. Checked
 * again on returning from the phone’s settings. Disabled notifications
 * stop every alert with the screen off, so that check comes first.
 */
@Composable
internal fun NightAlertsScreen(soundsOn: Boolean, onSounds: () -> Unit, onClose: () -> Unit) {
    BackHandler(onBack = onClose)
    val context = LocalContext.current
    var battery by remember { mutableStateOf(NightAlerts.batteryExempt(context)) }
    var dnd by remember { mutableStateOf(AlertNotifier.alarmsOverrideDoNotDisturb(context)) }
    var alarmsAllowed by remember { mutableStateOf(AlertNotifier.alarmsAllowed(context)) }
    var alarmsPostable by remember { mutableStateOf(AlertNotifier.alarmsPostable(context)) }
    var noBuzz by remember { mutableStateOf(AlertNotifier.emergencyWarning(context, true, false) == EmergencyChannelNotice.Warning.NoBuzz) }
    var ordinaryBlocked by remember { mutableStateOf(!AlertNotifier.allowed(context)) }
    var sent by remember(alarmsPostable) { mutableStateOf(false) }
    var ringer by remember { mutableStateOf(NightStartCheck.ringerProblem(NightAlerts.ringerMode(context))) }
    NightAlertChecks {
        battery = NightAlerts.batteryExempt(context)
        dnd = AlertNotifier.alarmsOverrideDoNotDisturb(context)
        alarmsAllowed = AlertNotifier.alarmsAllowed(context)
        alarmsPostable = AlertNotifier.alarmsPostable(context)
        noBuzz = AlertNotifier.emergencyWarning(context, true, false) == EmergencyChannelNotice.Warning.NoBuzz
        ordinaryBlocked = !AlertNotifier.allowed(context)
        ringer = NightStartCheck.ringerProblem(NightAlerts.ringerMode(context))
    }
    val maker = NightAlerts.makerAdvice(Build.MANUFACTURER.orEmpty(), Build.BRAND.orEmpty())
    val phoneLabel = remember(context) { { name: String -> SystemLabels.lookup(context, name) } }
    SettingsPageFrame(tr("התראות במהלך הלילה", "Alerts through the night"), onClose = onClose, closeLabel = tr("חזרה", "Back")) {
        SettingsGroup {
            if (ordinaryBlocked && !alarmsPostable) {
                item {
                    Step(
                        done = false,
                        title = tr("התראות", "Notifications"),
                        text = NightStartCheck.text(NightStartCheck.Problem.NotificationsOff),
                        button = tr("פתיחת הגדרות הטלפון", "Open the phone’s settings"),
                        onButton = { openNotificationSettings(context) },
                        blocking = true,
                    )
                }
            }
            item {
                Step(
                    done = soundsOn,
                    title = tr("צלילים בבית", "Sounds at home"),
                    text = NightAlerts.soundsText(soundsOn),
                    button = if (soundsOn) null else tr("פתחו את ״צלילים בבית״", "Open Sounds at home"),
                    onButton = onSounds,
                )
            }
            item {
                Step(
                    done = battery,
                    title = tr("סוללה", "Battery"),
                    text = NightAlerts.batteryText(battery, phoneLabel = phoneLabel),
                    button = if (battery) null else tr("פתחו את הגדרות הסוללה", "Open the battery list"),
                    onButton = { NightAlerts.openBatteryList(context) },
                )
            }
            if (maker != null) {
                item {
                    Step(
                        done = null,
                        title = tr("מנהל הסוללה של יצרן הטלפון", "The phone maker’s battery manager"),
                        text = maker,
                        button = tr("פתחו את פרטי האפליקציה של אוזן", "Open Ozen’s app info"),
                        onButton = { NightAlerts.openAppInfo(context) },
                    )
                }
            }
            item {
                Step(
                    done = dnd,
                    title = tr("צלילים דחופים ב״נא לא להפריע״", "Urgent sounds in Do Not Disturb"),
                    text = NightAlerts.dndText(dnd, alarmsAllowed, phoneLabel = phoneLabel, alarmsSilent = alarmsPostable && !alarmsAllowed),
                    button = if (dnd) null else tr("פתחו את הגדרות החירום", "Open the Emergency settings"),
                    onButton = { AlertNotifier.openAlarmSettings(context) },
                    sharesButtonLabel = noBuzz,
                )
            }
            if (noBuzz) {
                item {
                    Step(
                        done = false,
                        title = EmergencyChannelNotice.title(EmergencyChannelNotice.Warning.NoBuzz),
                        text = EmergencyChannelNotice.detail(EmergencyChannelNotice.Warning.NoBuzz),
                        button = tr("פתחו את הגדרות החירום", "Open the Emergency settings"),
                        onButton = { AlertNotifier.openAlarmSettings(context) },
                        sharesButtonLabel = !dnd,
                    )
                }
            }
            item {
                Step(
                    done = if (ringer == null) null else false,
                    title = tr("מצב שקט וטעינה", "Silent mode and charging"),
                    text = ringer?.let { NightStartCheck.text(it) } ?: tr(
                        "במצב שקט ייתכן שגם הרטט של ההתראות יושתק. כדאי להשאיר את הטלפון במצב רטט, בטעינה ובהישג יד.",
                        "Silent mode can mute vibrations too. Keep the phone on vibrate, charging, and near you.",
                    ),
                    button = null,
                    onButton = { },
                )
            }
            if (alarmsPostable) {
                item {
                    Column(modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp)) {
                        TestAlertButton(sent, BackgroundAlertPolicy.nightTestNotification) { sent = true }
                    }
                }
            }
        }
    }
}

@Composable
private fun Step(
    done: Boolean?,
    title: String,
    text: String,
    button: String?,
    onButton: () -> Unit,
    blocking: Boolean = false,
    sharesButtonLabel: Boolean = false,
) {
    val colors = MaterialTheme.colorScheme
    val type = MaterialTheme.typography
    val (icon, tint) = when (done) {
        true -> Icons.Rounded.CheckCircle to savedGreen()
        false -> Icons.Rounded.ErrorOutline to if (blocking) colors.error else cautionOrange()
        null -> Icons.Rounded.Info to colors.onSurfaceVariant
    }
    val label = when (done) {
        true -> tr("הושלם", "Completed")
        false -> tr("דורש בדיקה", "Needs checking")
        null -> null
    }
    Column(
        modifier = Modifier.fillMaxWidth().semantics { isTraversalGroup = true }
            .padding(horizontal = OzenSpacing.Page, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit),
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            if (done != null || title == tr("מצב שקט וטעינה", "Silent mode and charging")) {
                Text(
                    if (done == true) tr("בוצע", "Item done") else tr("דורש טיפול", "Needs attention"),
                    color = if (done == true) colors.onSurface else cautionOrange(),
                    fontWeight = FontWeight.Bold,
                )
            }
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(OzenSpacing.Unit)) {
                Text(
                    title,
                    modifier = Modifier.semantics {
                        heading()
                        if (label != null) stateDescription = label
                    },
                    style = type.titleMedium.copy(lineBreak = LineBreak.Heading),
                    fontWeight = FontWeight.SemiBold,
                    color = if (blocking) colors.error else colors.onSurface,
                )
            }
            Text(
                text,
                modifier = Modifier.fillMaxWidth(),
                style = type.bodyMedium.copy(lineBreak = LineBreak.Paragraph),
                color = if (blocking) colors.onSurface else colors.onSurfaceVariant,
            )
        }
        if (button != null) {
            TextButton(
                onClick = onButton,
                modifier = Modifier.fillMaxWidth().heightIn(min = OzenSpacing.MinTouch).semantics {
                    if (sharesButtonLabel) contentDescription = "$button, $title"
                },
                contentPadding = PaddingValues(horizontal = 12.dp, vertical = 10.dp),
            ) {
                Text(button, style = type.labelLarge.copy(lineBreak = LineBreak.Heading), textAlign = TextAlign.Center)
            }
        }
    }
}
