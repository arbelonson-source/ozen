package com.arbelonson.ozen

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material.icons.rounded.Star
import androidx.compose.material3.Icon
import androidx.compose.material3.Surface
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.core.SharedKind
import com.arbelonson.ozen.core.StarredConversation
import com.arbelonson.ozen.core.StarredLine
import com.arbelonson.ozen.core.TranscriptHistoryStore
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.EmptyState
import com.arbelonson.ozen.ui.SectionHeader
import com.arbelonson.ozen.ui.SettingRow
import com.arbelonson.ozen.ui.SettingsGroup
import com.arbelonson.ozen.ui.TrailingValue
import java.util.UUID
import kotlinx.coroutines.launch

/** History's way in, shown only when some saved line has a star, as on the iPhone. */
@Composable
internal fun StarredLinesRow(count: Int, onOpen: () -> Unit) {
    SettingsGroup {
        item {
            SettingRow(
                tr("שורות מסומנות", "Starred lines"),
                icon = Icons.Rounded.Star,
                onClick = onOpen,
                trailing = { TrailingValue("$count") },
            )
        }
    }
}

/**
 * Every starred line from every saved conversation, the newest conversation
 * first, as on the iPhone: the quick way back to "what did the doctor say
 * about the pills". A line opens its conversation where it was said, and
 * the list is read again on coming back, since a star taken away or a
 * conversation deleted there takes its lines off this list too.
 */
@Composable
internal fun StarredLinesScreen(conversations: SavedConversations, marksUncertain: Boolean, emphasizeNumbers: Boolean, captionSize: Double, onClose: () -> Unit, languageCode: String) {
    var opened by rememberSaveable { mutableStateOf<Pair<UUID, UUID>?>(null) }
    // Kept while a line's conversation is open, so Back finds the list where
    // it was; the lines are still read again behind it.
    var lines by remember { mutableStateOf<List<StarredLine>?>(null) }
    val place = rememberLazyListState()
    // A star refused after the phone turned is said here on the new screen.
    val starScreen = rememberSaveable { UUID.randomUUID().toString() }
    val refusedStars by HistoryStars.refused.collectAsState()
    val open = opened
    if (open != null) {
        ConversationScreen(conversations, open.first, query = "", marksUncertain = marksUncertain, emphasizeNumbers = emphasizeNumbers, captionSize = captionSize, onClose = { opened = null }, line = open.second, languageCode = languageCode)
        return
    }
    BackHandler(onBack = onClose)
    // Reads can finish out of order: only the newest is shown, or an older
    // read would bring back a line whose star had just come off. Each read
    // waits its turn after the stars taken off before it, wherever they
    // were asked: a removal still being saved as the list left the screen
    // was read as still there when the list came back.
    var reads by remember { mutableIntStateOf(0) }
    suspend fun reload() {
        val read = ++reads
        val found = HistoryStars.read { conversations.starredLines() }
        if (read == reads) lines = found
    }
    // A line whose star is coming off can't be asked again before the list
    // is read back: the second ask would have put the star back.
    val removing = remember { mutableSetOf<UUID>() }
    LaunchedEffect(Unit) { reload() }
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val shown = lines
    Screen(
        title = tr("שורות מסומנות", "Starred lines"),
        close = tr("חזרה", "Back"),
        onClose = onClose,
        actions = {
            if (!shown.isNullOrEmpty()) {
                TextButton(onClick = { scope.launch { shareOrSayFull(context) { starredShareSheet(context, shown, marksUncertain) } } }) {
                    Icon(Icons.Rounded.Share, contentDescription = null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(8.dp))
                    Text(tr("שיתוף", "Share"))
                }
            }
        },
    ) {
        when {
            shown == null -> LoadingNote(Icons.Rounded.Star)
            shown.isEmpty() -> EmptyState(
                icon = Icons.Rounded.Star,
                title = tr("אין שורות מסומנות", "No starred lines"),
                body = tr("לחיצה ארוכה על שורה בזמן השיחה מסמנת אותה כחשובה.", "Press and hold a line during the conversation to mark it as important."),
            )
            else -> {
                val now = System.currentTimeMillis() / 1_000.0
                LazyColumn(
                    modifier = Modifier.fillMaxSize(),
                    state = place,
                    contentPadding = PaddingValues(bottom = 24.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    for (group in StarredConversation.grouping(shown)) {
                        val slots = SavedLine.slotsOf(group.lines.map { it.segment })
                        item(key = "conversation-${group.sessionID}") {
                            StarredHeading(group.title, conversationHeading(group.startedAt, now = now, utcOffsetSeconds = group.lines.firstOrNull()?.utcOffsetSeconds))
                        }
                        items(group.lines, key = { it.id.toString() }) { line ->
                            StarredLineView(
                                SavedLine.of(line, markUncertain = marksUncertain, languageCode = languageCode, slots = slots),
                                emphasizeNumbers,
                                captionSize,
                                onOpen = { opened = line.sessionID to line.id },
                                onUnstar = {
                                    if (removing.add(line.id)) {
                                        lines = lines?.filterNot { it.id == line.id }
                                        scope.launch {
                                            if (HistoryStars.star(starScreen) { conversations.toggleStar(line.sessionID, line.id, to = false) } != null) ScreenReader.said(context, tr("הסימון הוסר", "Star removed"))
                                            reload()
                                            removing.remove(line.id)
                                        }
                                    }
                                },
                            )
                        }
                    }
                }
            }
        }
    }
    if (starScreen in refusedStars) StarNotChanged(onClose = { HistoryStars.seen(starScreen) })
}

/** A named conversation's heading says its name over its day and time, read as one heading, as on the iPhone. */
@Composable
private fun StarredHeading(title: String?, day: String) {
    if (title == null) {
        SectionHeader(day)
        return
    }
    Column(modifier = Modifier.semantics(mergeDescendants = true) { heading() }) {
        SectionHeader(title)
        Text(
            day,
            modifier = Modifier.padding(horizontal = 16.dp),
            style = MaterialTheme.typography.labelMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}

/** The star can come off from here too, as on the iPhone: only Copy was offered, and taking a star away meant finding the line inside its conversation. */
@Composable
private fun StarredLineView(line: SavedLine, emphasizeNumbers: Boolean, captionSize: Double, onOpen: () -> Unit, onUnstar: () -> Unit) {
    val copy = tr("העתקה", "Copy")
    val unstar = tr("הסרת הסימון", "Remove the star")
    val context = LocalContext.current
    val copyLine = { context.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText(copy, line.copied)) }
    var menu by remember { mutableStateOf(false) }
    Surface(shape = MaterialTheme.shapes.large, color = MaterialTheme.colorScheme.surfaceContainer, modifier = Modifier.fillMaxWidth()) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .onHold { menu = true }
                .clickable(role = Role.Button, onClick = onOpen)
                .clearAndSetSemantics {
                    CaptionSpeechText.speak(this, line.spoken, line.words, line.languageCode)
                    customActions = listOf(
                        CustomAccessibilityAction(copy) { copyLine(); true },
                        CustomAccessibilityAction(unstar) { onUnstar(); true },
                    )
                }
                .padding(16.dp),
        ) {
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                DropdownMenuItem(text = { Text(copy) }, onClick = { menu = false; copyLine() })
                DropdownMenuItem(text = { Text(unstar) }, onClick = { menu = false; onUnstar() })
            }
            LineDirection(line.rightToLeft) {
                Column(modifier = Modifier.fillMaxWidth()) {
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        line.time?.let { Text(it, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant) }
                        line.speaker?.let { Text(it, style = MaterialTheme.typography.labelLarge, color = SpeakerColour.of(line.cluster, it, onLightScreen(), line.slot)) }
                    }
                    val words = savedLineStyle(captionSize)
                    Row {
                        if (line.unsure) UnsureMark(words.fontSize.value.toDouble(), MaterialTheme.colorScheme.onSurfaceVariant)
                        Text(captionText(line.text, emphasizeNumbers, numberColor = null, decimalComma = usesDecimalComma(line.languageCode), languageCode = line.languageCode), style = words)
                    }
                }
            }
        }
    }
}

// Years of stars can outgrow a message as a long conversation does.
private fun starredShareSheet(context: Context, lines: List<StarredLine>, marksUncertain: Boolean): Intent {
    val now = System.currentTimeMillis() / 1_000.0
    return textShareSheet(
        context,
        tr("שורות מסומנות מתוך אוזן", "Starred lines from Ozen"),
        TranscriptHistoryStore.exportStarredText(lines, utcOffsetAt = ::localOffset, marksUncertain = marksUncertain),
        TranscriptHistoryStore.sharedFileName(SharedKind.Starred, null, now, localOffset(now)),
    )
}
