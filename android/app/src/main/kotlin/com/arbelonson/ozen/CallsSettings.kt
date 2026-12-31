package com.arbelonson.ozen

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Autorenew
import androidx.compose.material.icons.rounded.Call
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.FormatSize
import androidx.compose.material.icons.rounded.Info
import androidx.compose.material.icons.rounded.Link
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material.icons.rounded.Subtitles
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.arbelonson.ozen.core.CallLineState
import com.arbelonson.ozen.core.CallSettings
import com.arbelonson.ozen.core.CallText
import com.arbelonson.ozen.core.CallLine
import com.arbelonson.ozen.core.CallerVoice
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.Chevron
import com.arbelonson.ozen.ui.GroupFootnote
import com.arbelonson.ozen.ui.OzenScreen
import com.arbelonson.ozen.ui.OzenSpacing
import com.arbelonson.ozen.ui.PrimaryButton
import com.arbelonson.ozen.ui.SettingRow
import com.arbelonson.ozen.ui.SettingSwitchRow
import com.arbelonson.ozen.ui.SettingsGroup

/** What Settings needs to know of calls. */
internal class CallsAccess(val link: CallLine, val change: LinkChange, val microphoneGranted: () -> Boolean = { true }, val onChange: ((CallSettings) -> CallSettings) -> Unit)

/** One switch; everything else about calls appears once it is on. */
@Composable
internal fun CallsSection(calls: CallSettings, access: CallsAccess, quietHours: Boolean, onLink: () -> Unit) {
    val context = LocalContext.current
    val state by access.link.state.collectAsStateWithLifecycle()
    val needsAway by access.link.needsAwayAddress.collectAsStateWithLifecycle()
    var canShow by remember { mutableStateOf(CallNotifications.shown(context)) }
    LifecycleResumeEffect(Unit) {
        canShow = CallNotifications.shown(context)
        onPauseOrDispose {}
    }
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { canShow = CallNotifications.shown(context) }
    // A call shows as a notification while Ozen is away; the same question Alerts asks.
    val askForNotifications = {
        if (Build.VERSION.SDK_INT >= 33 && context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) ask.launch(Manifest.permission.POST_NOTIFICATIONS)
    }
    val microphone = microphoneAllowed(access.microphoneGranted)
    val askForMicrophone = rememberMicrophoneAsk(askForNotifications)
    var explaining by rememberSaveable { mutableStateOf(false) }
    if (explaining) WhyMicrophoneDialog(
        onAllow = {
            explaining = false
            askForMicrophone()
        },
        onDismiss = {
            explaining = false
            askForNotifications()
        },
    )
    SectionHeader(CallText.section)
    SettingsGroup(dividerInset = 56.dp) {
        item {
            SettingSwitchRow(CallText.takeCalls, calls.takesCalls, { on ->
                access.onChange { it.copy(takesCalls = on) }
                if (on && !microphone) explaining = true else if (on) askForNotifications()
            }, Modifier.testTag(TAKE_CALLS), icon = Icons.Rounded.Call)
        }
        if (calls.takesCalls) {
            item { LinkStatus(CallTexts.long(state, needsAway), ready = state == CallLineState.Ready && !needsAway, Modifier.padding(horizontal = OzenSpacing.Page)) }
            item { SettingRow(CallText.callLink, Modifier.testTag(OPEN_CALL_LINK), icon = Icons.Rounded.Link, onClick = onLink, trailing = { Chevron() }) }
            item {
                SettingSwitchRow(
                    CallText.simpleScreen, calls.usesSimpleScreen, { on -> access.onChange { it.copy(usesSimpleScreen = on) } },
                    icon = Icons.Rounded.FormatSize, subtitle = CallText.simpleScreenNote,
                )
            }
            if (!microphone) {
                item {
                    Column(Modifier.padding(horizontal = OzenSpacing.Page, vertical = OzenSpacing.Unit)) {
                        Caution(CallTexts.callersHearNothing)
                        TextButton(askForMicrophone, Modifier.heightIn(min = OzenSpacing.MinTouch).testTag(ALLOW_MICROPHONE)) { Text(CallTexts.allowMicrophone) }
                    }
                }
            }
            if (!canShow) {
                item {
                    Column(Modifier.padding(horizontal = OzenSpacing.Page, vertical = OzenSpacing.Unit)) {
                        Caution(CallText.notificationsOff)
                        TextButton(onClick = { openNotificationSettings(context) }) { Text(tr("פתיחת הגדרות הטלפון", "Open the phone’s settings")) }
                    }
                }
            }
        }
    }
    GroupFootnote(
        if (calls.takesCalls) {
            listOfNotNull(CallText.onlyWhileOpen, CallText.quietHours.takeIf { quietHours }, CallTexts.lockedPhone, CallText.notForEmergencies).joinToString(" ")
        } else {
            CallText.linkIntro + " " + CallText.linkNeeds
        },
    )
    if (calls.takesCalls) {
        SectionHeader(CallText.callerVoice)
        SettingsGroup {
            for ((way, name) in listOf(CallerVoice.Ear to CallText.callerVoiceEar, CallerVoice.Aloud to CallText.callerVoiceLoud, CallerVoice.Off to CallText.callerVoiceNone)) {
                item { ChoiceRow(name, null, selected = calls.callerVoice == way) { access.onChange { it.copy(callerVoice = way) } } }
            }
        }
        GroupFootnote(CallText.callerVoiceNote)
    }
}

@Composable
internal fun CallLinkPage(calls: CallSettings, access: CallsAccess, soundsOnly: Boolean, onClose: () -> Unit) {
    BackHandler(onBack = onClose)
    val context = LocalContext.current
    val focus = LocalFocusManager.current
    val state by access.link.state.collectAsStateWithLifecycle()
    val link by access.link.link.collectAsStateWithLifecycle()
    val needsAway by access.link.needsAwayAddress.collectAsStateWithLifecycle()
    var asking by rememberSaveable { mutableStateOf(false) }
    val change by access.change.step.collectAsStateWithLifecycle()
    val making = change == LinkChange.Step.Making
    var name by rememberSaveable(calls.nameShownToCallers) { mutableStateOf(calls.nameShownToCallers) }
    val typed by rememberUpdatedState(name)
    val saved by rememberUpdatedState(calls.nameShownToCallers)
    // Saved once it is typed and not at every letter: callers' line is opened again with each new name.
    val saveName = {
        val now = typed.trim()
        if (now != saved) access.onChange { it.copy(nameShownToCallers = now) }
    }
    DisposableEffect(Unit) {
        onDispose {
            saveName()
            access.change.forget()
        }
    }
    OzenScreen(CallText.callLink, onBack = onClose) {
        Text(CallText.linkIntro, style = MaterialTheme.typography.bodyLarge)
        LinkStatus(if (soundsOnly) CallText.soundsOnlyNow else CallTexts.long(state, needsAway), ready = state == CallLineState.Ready && !needsAway && !soundsOnly)
        PrimaryButton(CallText.shareLink, onClick = { link?.let { share(context, it) } }, Modifier.fillMaxWidth().testTag(SHARE_CALL_LINK), Icons.Rounded.Share, enabled = link != null && !making)
        LinkChange.words(change)?.let { Text(it, Modifier.padding(horizontal = OzenSpacing.Page).politeAfterAlerts(it), style = MaterialTheme.typography.bodyMedium) }
        SettingsGroup(dividerInset = 56.dp) {
            item { SettingRow(CallText.newLink, Modifier.testTag(MAKE_NEW_LINK), icon = Icons.Rounded.Autorenew, onClick = { asking = true }, enabled = link != null && !making, trailing = { Chevron() }) }
        }
        SettingsGroup(dividerInset = 56.dp) {
            item {
                OutlinedTextField(
                    name,
                    { name = it.replace('\n', ' ').take(CallTexts.LONGEST_NAME) },
                    Modifier.fillMaxWidth().padding(OzenSpacing.Page).testTag(NAME_CALLERS_SEE).onFocusChanged { if (!it.isFocused) saveName() },
                    label = { Text(CallText.shownName) },
                    supportingText = { Text(CallText.shownNameNote) },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
                    keyboardActions = KeyboardActions(onDone = { focus.clearFocus() }),
                )
            }
            item {
                SettingSwitchRow(
                    CallText.showHeard, calls.showsCallerWhatWasHeard, { on -> access.onChange { it.copy(showsCallerWhatWasHeard = on) } },
                    icon = Icons.Rounded.Subtitles, subtitle = CallText.showHeardNote,
                )
            }
        }
        for (note in listOf(CallText.linkNeeds, CallText.onlyWhileOpen, CallText.quietAtNight, CallText.privacy, CallText.notForEmergencies)) {
            Text(note, Modifier.padding(horizontal = OzenSpacing.Page), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        Column(Modifier.padding(bottom = OzenSpacing.Section)) {}
    }
    if (asking) NewLinkDialog(
        onMake = {
            asking = false
            access.change.make()
        },
        onDismiss = { asking = false },
    )
}

@Composable
private fun LinkStatus(text: String, ready: Boolean, modifier: Modifier = Modifier) {
    val color = if (ready) savedGreen() else cautionOrange()
    Row(
        modifier.padding(vertical = OzenSpacing.Unit).testTag(CALL_LINK_STATUS).politeAfterAlerts(text, mergeDescendants = true),
        horizontalArrangement = Arrangement.spacedBy(OzenSpacing.Unit),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(if (ready) Icons.Rounded.CheckCircle else Icons.Rounded.Info, contentDescription = null, tint = color)
        Text(text, style = MaterialTheme.typography.titleSmall, color = color)
    }
}

private fun share(context: Context, link: String) {
    val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, CallText.shareMessage(link))
    context.startActivity(Intent.createChooser(send, null))
}

internal const val TAKE_CALLS = "takeCalls"
internal const val OPEN_CALL_LINK = "openCallLink"
internal const val SHARE_CALL_LINK = "shareCallLink"
internal const val MAKE_NEW_LINK = "makeNewLink"
internal const val NAME_CALLERS_SEE = "nameCallersSee"
internal const val CALL_LINK_STATUS = "callLinkStatus"
