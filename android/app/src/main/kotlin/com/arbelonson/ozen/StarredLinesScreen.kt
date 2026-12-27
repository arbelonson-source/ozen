package com.arbelonson.ozen

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.SizeTransform
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyItemScope
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material.icons.rounded.Star
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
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
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.text
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.SharedKind
import com.arbelonson.ozen.core.SpeakerColorSlots
import com.arbelonson.ozen.core.StarredConversation
import com.arbelonson.ozen.core.StarredLine
import com.arbelonson.ozen.core.TranscriptHistoryStore
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.Chevron
import com.arbelonson.ozen.ui.EmptyState
import com.arbelonson.ozen.ui.OzenSpacing
import com.arbelonson.ozen.ui.SettingRow
import com.arbelonson.ozen.ui.TrailingValue
import java.util.UUID
import kotlinx.coroutines.launch

/** History's way in, shown only when some saved line has a star, as on the iPhone. */
@Composable
internal fun StarredLinesRow(count: Int, onOpen: () -> Unit) {
    SettingRow(
        tr("שורות מסומנות", "Starred lines"),
        icon = Icons.Rounded.Star,
        onClick = onOpen,
        trailing = { StarredCount(count) },
    )
}

@Composable
private fun StarredCount(count: Int) {
    if (ReducedMotion.isOn()) {
        TrailingValue("$count")
        return
    }
    Row(verticalAlignment = Alignment.CenterVertically) {
        AnimatedContent(
            targetState = count,
            // Only the current total belongs to the row while both numbers are drawn.
            modifier = Modifier.clearAndSetSemantics { text = AnnotatedString("$count") },
            contentAlignment = Alignment.CenterEnd,
            transitionSpec = {
                val direction = targetState.compareTo(initialState)
                val enter = slideInVertically(tween(190)) { direction * it } + fadeIn(tween(130, delayMillis = 40))
                val exit = slideOutVertically(tween(150)) { -direction * it } + fadeOut(tween(100))
                (enter togetherWith exit).using(SizeTransform { _, _ -> tween(180) })
            },
            label = "starred line count",
        ) { total -> TrailingValue("$total", chevron = false) }
        Chevron()
    }
}

private fun LazyItemScope.starredItemMotion(): Modifier =
    if (ReducedMotion.isOn()) Modifier else Modifier.animateItem(
        fadeInSpec = tween(140, delayMillis = 50),
        placementSpec = tween(190, delayMillis = 30),
        fadeOutSpec = tween(100),
    )

private data class StarredSection(
    val group: StarredConversation,
    val slots: SpeakerColorSlots = SavedLine.slotsOf(group.lines.map { it.segment }),
) {
    fun without(line: StarredLine): StarredSection? {
        if (group.sessionID != line.sessionID) return this
        val rest = group.lines.filterNot { it.id == line.id }
        return if (rest.isEmpty()) null else copy(group = group.copy(lines = rest))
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
    var sections by remember { mutableStateOf<List<StarredSection>?>(null) }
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
        val found = HistoryStars.read {
            StarredConversation.grouping(conversations.starredLines()).map { StarredSection(it) }
        }
        if (read == reads) sections = found
    }
    // A line whose star is coming off can't be asked again before the list
    // is read back: the second ask would have put the star back.
    val removing = remember { mutableSetOf<UUID>() }
    LaunchedEffect(Unit) { reload() }
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val shown = sections
    val emptyReveal = if (shown == null || ReducedMotion.isOn()) null else animateFloatAsState(
        targetValue = if (shown.isEmpty()) 1f else 0f,
        animationSpec = if (shown.isEmpty()) tween(190) else snap(),
        label = "last star removed",
    )
    Screen(
        title = tr("שורות מסומנות", "Starred lines"),
        close = tr("חזרה", "Back"),
        onClose = onClose,
        actions = {
            if (!shown.isNullOrEmpty()) {
                TextButton(
                    modifier = Modifier.heightIn(min = OzenSpacing.MinTouch),
                    onClick = {
                        scope.launch {
                            shareOrSayFull(context) { starredShareSheet(context, shown.flatMap { it.group.lines }, marksUncertain) }
                        }
                    },
                ) {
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
                modifier = Modifier.graphicsLayer {
                    val amount = emptyReveal?.value ?: 1f
                    alpha = amount
                    translationY = (1f - amount) * 10.dp.toPx()
                }.verticalScroll(rememberScrollState()),
                icon = Icons.Rounded.Star,
                title = tr("אין שורות מסומנות", "No starred lines"),
                body = tr("לחיצה ארוכה על שורה בזמן השיחה מסמנת אותה כחשובה.", "Press and hold a line during the conversation to mark it as important."),
            )
            else -> {
                val now = System.currentTimeMillis() / 1_000.0
                LazyColumn(
                    modifier = Modifier.fillMaxSize(),
                    state = place,
                    contentPadding = PaddingValues(bottom = OzenSpacing.Section),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    shown.forEachIndexed { sectionIndex, (group, slots) ->
                        item(key = "conversation-${group.sessionID}", contentType = "heading") {
                            StarredHeading(
                                group.title,
                                conversationHeading(group.startedAt, now = now, utcOffsetSeconds = group.lines.firstOrNull()?.utcOffsetSeconds),
                                first = sectionIndex == 0,
                                modifier = starredItemMotion(),
                            )
                        }
                        itemsIndexed(group.lines, key = { _, line -> line.id.toString() }) { index, line ->
                            val saved = remember(line, marksUncertain, languageCode, slots, Localization.locale) {
                                SavedLine.of(line, markUncertain = marksUncertain, languageCode = languageCode, slots = slots)
                            }
                            StarredLineView(
                                saved,
                                emphasizeNumbers,
                                captionSize,
                                first = index == 0,
                                last = index == group.lines.lastIndex,
                                modifier = starredItemMotion(),
                                onOpen = { opened = line.sessionID to line.id },
                                onUnstar = {
                                    if (removing.add(line.id)) {
                                        sections = sections?.mapNotNull { it.without(line) }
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

/** Keep the day with a short title, or give it a full line when either needs the space. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun StarredHeading(title: String?, day: String, first: Boolean, modifier: Modifier = Modifier) {
    FlowRow(
        modifier = modifier.fillMaxWidth().padding(horizontal = OzenSpacing.Page)
            .padding(top = if (first) 8.dp else 20.dp, bottom = 4.dp)
            .semantics(mergeDescendants = true) { heading() },
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Text(
            title ?: day,
            modifier = Modifier.alignByBaseline(),
            style = MaterialTheme.typography.titleMedium,
            fontWeight = FontWeight.SemiBold,
            color = MaterialTheme.colorScheme.onSurface,
        )
        if (title != null) {
            Text(day, modifier = Modifier.alignByBaseline(), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

/** The star can come off from here too, as on the iPhone: only Copy was offered, and taking a star away meant finding the line inside its conversation. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun StarredLineView(
    line: SavedLine,
    emphasizeNumbers: Boolean,
    captionSize: Double,
    first: Boolean,
    last: Boolean,
    onOpen: () -> Unit,
    onUnstar: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val jump = tr("מעבר לשורה בשיחה", "Jump to this line in the conversation")
    val copy = tr("העתקה", "Copy")
    val unstar = tr("הסרת הסימון", "Remove the star")
    val context = LocalContext.current
    val copyLine = { context.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText(copy, line.copied)) }
    var menu by remember { mutableStateOf(false) }
    val caption = remember(line.text, line.languageCode, emphasizeNumbers) {
        captionText(line.text, emphasizeNumbers, numberColor = null, decimalComma = usesDecimalComma(line.languageCode), languageCode = line.languageCode)
    }
    val top = if (first) 16.dp else 4.dp
    val bottom = if (last) 16.dp else 4.dp
    Surface(
        shape = RoundedCornerShape(top, top, bottom, bottom),
        color = MaterialTheme.colorScheme.surfaceContainer,
        modifier = modifier.fillMaxWidth(),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .onHold { menu = true }
                .clickable(role = Role.Button, onClickLabel = jump, onClick = onOpen)
                .clearAndSetSemantics {
                    CaptionSpeechText.speak(this, line.spoken, line.words, line.languageCode)
                    customActions = listOf(
                        CustomAccessibilityAction(copy) { copyLine(); true },
                        CustomAccessibilityAction(unstar) { onUnstar(); true },
                    )
                }
                .padding(horizontal = OzenSpacing.Page, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit),
        ) {
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                DropdownMenuItem(text = { Text(copy) }, onClick = { menu = false; copyLine() })
                DropdownMenuItem(text = { Text(unstar) }, onClick = { menu = false; onUnstar() })
            }
            LineDirection(line.rightToLeft) {
                val words = savedLineStyle(captionSize)
                Row(Modifier.fillMaxWidth()) {
                    if (line.unsure) UnsureMark(words.fontSize.value.toDouble(), MaterialTheme.colorScheme.onSurfaceVariant)
                    Text(caption, style = words, color = MaterialTheme.colorScheme.onSurface)
                }
            }
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(OzenSpacing.Unit),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                LineDirection(line.rightToLeft) {
                    FlowRow(
                        modifier = Modifier.weight(1f),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        line.time?.let { Text(it, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant) }
                        line.speaker?.let { Text(it, style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.SemiBold, color = SpeakerColour.of(line.cluster, it, onLightScreen(), line.slot)) }
                    }
                }
                Chevron()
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
