package com.arbelonson.ozen

import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.view.View
import android.view.accessibility.AccessibilityNodeInfo
import android.net.Uri
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.MutableTransitionState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.DragInteraction
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.History
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.KeyboardArrowUp
import androidx.compose.material.icons.rounded.MoreHoriz
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material.icons.rounded.Star
import androidx.compose.material.icons.rounded.Subtitles
import androidx.compose.material.icons.rounded.UploadFile
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.AssistChip
import androidx.compose.material3.AssistChipDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilterChip
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionOnScreen
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.collapse
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.expand
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.text
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.unit.toSize
import androidx.core.content.FileProvider
import com.arbelonson.ozen.core.ByteSize
import com.arbelonson.ozen.core.CaptionColours
import com.arbelonson.ozen.core.CaptionConfidence
import com.arbelonson.ozen.core.CaptionLayout
import com.arbelonson.ozen.core.ConversationStats
import com.arbelonson.ozen.core.DisplayPreferences
import com.arbelonson.ozen.core.ExportAllOutcome
import com.arbelonson.ozen.core.HistoryDays
import com.arbelonson.ozen.core.HistoryReadRetry
import com.arbelonson.ozen.core.HistoryRereads
import com.arbelonson.ozen.core.HistoryRetention
import com.arbelonson.ozen.core.HistorySubtitles
import com.arbelonson.ozen.core.OnThisDay
import com.arbelonson.ozen.core.SavedSegment
import com.arbelonson.ozen.core.SharedFileName
import com.arbelonson.ozen.core.SharedKind
import com.arbelonson.ozen.core.SpeakerColorSlots
import com.arbelonson.ozen.core.StarredLine
import com.arbelonson.ozen.core.TranscriptHistoryStore
import com.arbelonson.ozen.core.TranscriptSessionRecord
import com.arbelonson.ozen.core.TranscriptSessionSummary
import com.arbelonson.ozen.core.WordFix
import com.arbelonson.ozen.core.WordFixResult
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.Chevron
import com.arbelonson.ozen.ui.DialogText
import com.arbelonson.ozen.ui.EmptyState
import com.arbelonson.ozen.ui.GroupFootnote
import com.arbelonson.ozen.ui.OzenScreen
import com.arbelonson.ozen.ui.OzenSpacing
import com.arbelonson.ozen.ui.ProgressState
import com.arbelonson.ozen.ui.SectionHeader
import com.arbelonson.ozen.ui.SettingRow
import com.arbelonson.ozen.ui.SettingSwitchRow
import com.arbelonson.ozen.ui.SettingsGroup
import com.arbelonson.ozen.ui.TonalButton
import com.arbelonson.ozen.ui.TrailingValue
import java.io.IOException
import java.time.Instant
import java.time.ZoneId
import java.util.UUID
import kotlin.math.roundToInt
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** What the History screen reads and changes: the saved conversations, and the one still being captioned. */
interface SavedConversations {
    fun list(): List<TranscriptSessionSummary>

    fun listForExport(): List<TranscriptSessionSummary?> = list()

    suspend fun historyForDisplay(query: String): TranscriptHistoryStore.Listing = withContext(Dispatchers.IO) {
        if (query.isNotBlank()) return@withContext TranscriptHistoryStore.Listing(search(query), null, 0)
        val listed = listForExport()
        TranscriptHistoryStore.Listing(listed.filterNotNull(), emptyList(), listed.count { it == null })
    }

    /** The conversations where every word of [query] was said, each previewed by the line that matched. */
    fun search(query: String): List<TranscriptSessionSummary>

    /**
     * The conversation as History shows it, or null when it is gone. Throws
     * when its file is there but can't be read just now: the conversation
     * open in History then stays as it is shown, and one being opened says
     * it can't be read just now and is read again.
     */
    @Throws(IOException::class)
    fun load(id: UUID): TranscriptSessionRecord?

    /** Every starred line of every saved conversation, newest conversation first. */
    fun starredLines(): List<StarredLine>

    fun sizeOnDisk(): Long

    fun hasPendingDeletion(): Boolean = false

    val lastSaveFailure: String?

    fun delete(id: UUID)

    /** The phone's own wording for a delete it refused, kept for a sent report and never shown on the screen. */
    fun noteDeleteFailure(detail: String) {}

    /** Deletes every saved conversation, the one still being captioned too. */
    fun deleteAll()

    /** Names a conversation, or takes its name away with a blank one: false when the name was lost. */
    fun rename(id: UUID, title: String): Boolean

    /**
     * Stars a saved line or takes its star away: [to] when given (the
     * starred lines list's Remove the star asks for no star), else the other
     * state of what History shows. Its new state, or null when it is gone or
     * could not be saved.
     */
    fun toggleStar(sessionID: UUID, segmentID: UUID, to: Boolean? = null): Boolean?

    /** Fixes a word of a saved line, in the text it has now, and says whether it was saved, or why not (still being heard, gone, without that word now, or not readable just now). */
    fun fixLine(sessionID: UUID, segmentID: UUID, heard: String, written: String): WordFixResult

    fun saveWordFix(heard: String, written: String, everyTime: Boolean)

    /** The saved word fixes, so Fix it every time can say when the list is full. */
    fun wordFixes(): List<WordFix>

    fun switchSaving(on: Boolean)

    suspend fun keepFor(retention: HistoryRetention)

    fun opened(id: UUID)

    fun doneWith(id: UUID)

    fun isCurrent(id: UUID): Boolean
}

/**
 * Past conversations by day, as on the iPhone: search what was said, open one
 * to read it back, or delete it. Everything stays on the phone.
 */
@Composable
fun HistoryScreen(
    conversations: SavedConversations,
    saving: Boolean,
    retention: HistoryRetention,
    marksUncertain: Boolean,
    emphasizeNumbers: Boolean,
    captionSize: Double,
    onClose: () -> Unit,
    languageCode: String,
    onTranscribe: ((Uri) -> Unit)? = null,
) {
    var openID by rememberSaveable { mutableStateOf<String?>(null) }
    var query by rememberSaveable { mutableStateOf("") }
    var speakerFilter by rememberSaveable { mutableStateOf<String?>(null) }
    // Kept while a conversation or the starred lines are open, so Back finds
    // the list as she left it, as on the iPhone, not reloading from the top.
    var loaded by remember { mutableStateOf<HistoryList?>(null) }
    val search = HistorySearch(query, speakerFilter, loaded?.query)
    // One sweep for each new result set. Scrolling and returning from a conversation never restart it.
    val sweep = if (search.isCurrent && search.query.isNotEmpty() && !ReducedMotion.isOn()) {
        val travel = remember(search.query, speakerFilter) { Animatable(0f) }
        LaunchedEffect(travel) { travel.animateTo(1f, tween(350)) }
        travel.asState()
    } else null
    var exportSkipped by rememberSaveable { mutableIntStateOf(0) }
    val shortWindow = shortHistoryWindow()
    // Search occupies item zero only on a short screen. Keep the same
    // result at the top if the phone turns or the text size changes.
    val header = if (shortWindow) 1 else 0
    val place = rememberSaveable(saver = listSaver<LazyListState, Int>(
        save = { listOf(it.firstVisibleItemIndex, it.firstVisibleItemScrollOffset, header) },
        restore = { (index, offset, savedHeader) ->
            if (index == 0 && savedHeader != header) LazyListState()
            else LazyListState(index + header - savedHeader, offset)
        },
    )) { LazyListState() }
    val open = openID
    if (open != null) {
        ConversationScreen(conversations, UUID.fromString(open), search.query, marksUncertain, emphasizeNumbers, captionSize, onClose = { openID = null }, languageCode = languageCode)
        return
    }
    var showingStarred by rememberSaveable { mutableStateOf(false) }
    if (showingStarred) {
        StarredLinesScreen(conversations, marksUncertain, emphasizeNumbers, captionSize, onClose = { showingStarred = false }, languageCode = languageCode)
        return
    }
    BackHandler(onBack = onClose)
    val pickRecording = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { picked -> picked?.let { onTranscribe?.invoke(it) } }
    var reloads by remember { mutableIntStateOf(0) }
    val searching = search.query.isNotEmpty()
    // Every search reads every saved conversation, so it waits for a pause
    // in typing and runs off the main thread; a newer search cancels this one.
    LaunchedEffect(reloads, search.query) {
        val revision = reloads
        if (searching) delay(250)
        val (summaries, damagedDates, unreadable, expiryFailed) = conversations.historyForDisplay(search.query)
        val list = withContext(Dispatchers.IO) {
            val now = System.currentTimeMillis() / 1_000.0
            HistoryList(
                revision = revision,
                query = search.query,
                summaries = summaries,
                unreadable = unreadable,
                damagedDates = damagedDates,
                now = now,
                size = if (searching) "" else ByteSize.text(conversations.sizeOnDisk()),
                hasDeletableItems = !searching && (summaries.isNotEmpty() || unreadable > 0 || conversations.hasPendingDeletion()),
                onThisDate = if (searching) emptyList() else OnThisDay.matches(summaries, now, ::localOffset).take(3),
                expiryFailed = expiryFailed,
            )
        }
        loaded = list
        speakerFilter = TranscriptSessionSummary.speakerFilter(speakerFilter, keptAfterLoading = list.summaries, everyConversation = !searching)
    }
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    var pendingRetentionValue by rememberSaveable { mutableStateOf<String?>(null) }
    var pendingDeletionID by rememberSaveable { mutableStateOf<String?>(null) }
    var confirmingDeleteAll by rememberSaveable { mutableStateOf(false) }
    var deleteFailed by rememberSaveable { mutableStateOf(false) }
    val pendingRetention = pendingRetentionValue?.let(HistoryRetention::fromRawValue)
    val pendingDeletion = pendingDeletionID?.let { id -> loaded?.summaries?.firstOrNull { it.id.toString() == id } }
    val deletes = remember { HistoryDeletes(log = conversations::noteDeleteFailure) }
    val deleting = { delete: () -> Unit ->
        scope.launch {
            val outcome = deletes.run(delete)
            if (outcome is HistoryDeletes.Outcome.Failed) deleteFailed = true
            if (outcome !is HistoryDeletes.Outcome.Ignored) reloads += 1
        }
        Unit
    }
    val keepFor = { choice: HistoryRetention ->
        scope.launch {
            conversations.keepFor(choice)
            reloads += 1
        }
        Unit
    }
    // Keep other rows in place while waiting for the result of a deletion.
    val canDeleteAll = search.showsAll && !deletes.busy &&
        loaded?.let { it.revision == reloads && it.hasDeletableItems } == true
    Screen(
        title = tr("היסטוריה", "History"),
        close = tr("סגירה", "Close"),
        onClose = onClose,
        actions = {
            TextButton(onClick = { confirmingDeleteAll = true }, enabled = canDeleteAll) {
                Text(tr("מחיקת הכול", "Delete all"), color = if (canDeleteAll) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant)
            }
        },
    ) {
        TranscriptHistoryStore.exportAllSkippedNotice(exportSkipped)?.let { notice ->
            Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(notice, modifier = Modifier.weight(1f))
                TextButton(onClick = { exportSkipped = 0 }, modifier = Modifier.testTag("dismiss-export-notice")) {
                    Text(tr("סגירה", "Close"))
                }
            }
        }
        val shown = loaded
        if (shown == null) {
            LoadingNote()
        } else {
            val expiryFailed by shown.expiryFailed.collectAsState()
            val chosen = speakerFilter
            val days = remember(shown, chosen, search.isCurrent) {
                HistoryDays.grouped(search.results(shown.summaries), now = shown.now, preserveOrder = searching, utcOffsetSeconds = ::localOffset)
            }
            val names = remember(shown, chosen, search.isCurrent) { search.speakers(shown.summaries) }
            val compactList = shortWindow && shown.summaries.isNotEmpty()
            val stars = remember(shown, search.showsAll) { if (search.showsAll) shown.summaries.sumOf { it.starredCount } else 0 }
            val keyboard = LocalSoftwareKeyboardController.current
            val focus = LocalFocusManager.current
            LaunchedEffect(place, keyboard) {
                place.interactionSource.interactions.collect { if (it is DragInteraction.Start) keyboard?.hide() }
            }
            val field: @Composable () -> Unit = {
                SearchField(query) { value ->
                    if (value.trim() != search.query) place.requestScrollToItem(0)
                    query = value
                }
            }
            // Keep search within reach on a long list. On short screens let it scroll away with the controls.
            if (!shortWindow) field()
            LazyColumn(
                modifier = Modifier.fillMaxSize().imePadding(),
                state = place,
                contentPadding = PaddingValues(bottom = 24.dp),
            ) {
                if (shortWindow) item(key = "search") { field() }
                if (saving && conversations.lastSaveFailure != null) item(key = "save-failure") {
                    Text(
                        tr(
                            "השמירה האחרונה של שיחה נכשלה, כנראה כי נגמר המקום בטלפון. ייתכן שמה שנאמר מאז לא נשמר.",
                            "The last conversation save failed, probably because the phone is out of space. What was said since then may not have been saved.",
                        ),
                        color = MaterialTheme.colorScheme.error,
                        modifier = Modifier.padding(horizontal = 16.dp),
                    )
                }
                // Keep the field mounted while typing, without allowing a tap on a stale match.
                if (!search.isCurrent) {
                    item(key = "waiting") {
                        val waiting = tr("רק רגע", "Just a moment")
                        if (ReducedMotion.isOn()) {
                            Text(waiting, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(horizontal = OzenSpacing.Page))
                        } else {
                            LinearProgressIndicator(modifier = Modifier.fillMaxWidth().semantics { contentDescription = waiting })
                        }
                    }
                    return@LazyColumn
                }
                if (names.isNotEmpty()) item(key = "speakers") {
                    SpeakerFilterChips(names, chosen) { name ->
                        keyboard?.hide()
                        speakerFilter = if (name == chosen) null else name
                    }
                }
                val allUnreadable = search.showsAll && shown.summaries.isEmpty() && shown.unreadable > 0
                if (allUnreadable) item(key = "unreadable") {
                    TranscriptHistoryStore.exportAllSkippedNotice(shown.unreadable)?.let { notice ->
                        Text(notice, color = MaterialTheme.colorScheme.error, modifier = Modifier.padding(horizontal = OzenSpacing.Page))
                    }
                }
                if (days.isEmpty() && !allUnreadable) item(key = "empty") {
                    val message = HistoryTexts.emptyMessage(search.query, saving, chosen)
                    if (search.showsAll) {
                        EmptyState(
                            icon = Icons.Rounded.History,
                            title = tr("שיחות", "Conversations"),
                            body = message,
                            modifier = Modifier.semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite },
                        )
                    } else {
                        Column(
                            Modifier.fillMaxWidth().padding(OzenSpacing.Page),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            HistorySearchIllustration(sweep)
                            Text(
                                message,
                                style = MaterialTheme.typography.titleMedium,
                                textAlign = TextAlign.Center,
                                modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
                            )
                            TonalButton(tr("הצגת כל השיחות", "Show all conversations"), onClick = {
                                focus.clearFocus()
                                query = ""
                                speakerFilter = null
                                place.requestScrollToItem(0)
                            })
                        }
                    }
                }
                if (search.showsAll && retention != HistoryRetention.Forever && expiryFailed) {
                    item(key = "expiryFailed") { ExpiryFailedNotice() }
                }
                val controlsFirst = compactList || !saving || shown.summaries.size > 3
                fun androidx.compose.foundation.lazy.LazyListScope.savingControls() {
                    if (search.showsAll) item(key = "saving") {
                        var open by rememberSaveable { mutableStateOf(!saving) }
                        if (controlsFirst && saving) {
                            HistoryDisclosure(tr("שמירת שיחות", "Saving conversations"), open) { open = !open }
                        }
                        if (!controlsFirst || !saving || open) SavingSection(
                            saving = saving,
                            retention = retention,
                            size = shown.size,
                            onSaving = conversations::switchSaving,
                            onRetention = shown.damagedDates?.let { dates ->
                                { choice ->
                                    val count = choice.expiringCount(shown.summaries, System.currentTimeMillis() / 1_000.0, dates)
                                    if (count != 0) pendingRetentionValue = choice.rawValue else keepFor(choice)
                                }
                            },
                            onShareAll = if (shown.summaries.isNotEmpty()) {
                                {
                                    scope.launch {
                                        var skipped = 0
                                        shareOrSayFull(context) { allConversationsShareSheet(context, conversations, marksUncertain, languageCode) { skipped = it } }
                                        exportSkipped = skipped
                                    }
                                }
                            } else {
                                null
                            },
                        )
                    }
                }
                fun androidx.compose.foundation.lazy.LazyListScope.shortcuts() {
                    if (search.showsAll && (stars > 0 || onTranscribe != null)) item(key = "shortcuts") {
                        SettingsGroup(modifier = Modifier.padding(vertical = 10.dp), dividerInset = 56.dp) {
                            if (stars > 0) item {
                                StarredLinesRow(stars, onOpen = { showingStarred = true })
                            }
                            if (onTranscribe != null) item {
                                SettingRow(
                                    tr("המרת הקלטה לטקסט", "Transcribe a recording"),
                                    icon = Icons.Rounded.UploadFile,
                                    subtitle = if (compactList) null else tr("הודעה קולית, הרצאה או סרטון. ההקלטה נשארת בטלפון.", "A voice note, lecture or video. The recording stays on this phone."),
                                    onClick = { pickRecording.launch(arrayOf("audio/*", "video/*")) },
                                    modifier = Modifier.testTag("history-transcribe"),
                                )
                            }
                        }
                    }
                }
                if (search.showsAll && shown.onThisDate.isNotEmpty()) item(key = "on-this-date") {
                    Column(modifier = Modifier.testTag(ON_THIS_DATE), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        SectionHeader(tr("בתאריך הזה בשנים קודמות", "On this date in earlier years"))
                        for (session in shown.onThisDate) {
                            ConversationRowView(
                                ConversationRow.of(session, languageCode = languageCode, anniversaryAsOf = shown.now),
                                onOpen = { openID = session.id.toString() },
                                onDelete = { pendingDeletionID = session.id.toString() },
                            )
                        }
                    }
                }
                if (controlsFirst) shortcuts()
                if (controlsFirst) savingControls()
                for (day in days) {
                    item(key = "day-${day.id}", contentType = "day") { Text(day.title, fontSize = 20.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(start = 6.dp, top = 18.dp, bottom = 8.dp).semantics { heading() }) }
                    itemsIndexed(day.sessions, key = { _, item -> item.id.toString() }, contentType = { _, _ -> "conversation" }) { index, session ->
                        // A deleted conversation fades and the rest close up over it.
                        Box(if (search.showsAll && !ReducedMotion.isOn()) Modifier.animateItem() else Modifier) {
                            ConversationRowView(
                                ConversationRow.of(session, languageCode = languageCode),
                                onOpen = { openID = session.id.toString() },
                                onDelete = { pendingDeletionID = session.id.toString() },
                                first = index == 0,
                                last = index == day.sessions.lastIndex,
                                isSearchResult = searching,
                                sweep = sweep,
                            )
                        }
                    }
                }
                if (!controlsFirst) shortcuts()
                if (!controlsFirst) savingControls()

            }
        }
    }
    val list = loaded
    if (pendingRetention != null && list?.damagedDates != null) {
        val choice = pendingRetention
        val now = System.currentTimeMillis() / 1_000.0
        val cutoff = choice.cutoff(now)
        AlertDialog(
            onDismissRequest = { pendingRetentionValue = null },
            title = { Text(HistoryTexts.expiryWarning(choice.expiringCount(list.summaries, now, list.damagedDates) ?: 0)) },
            text = {
                val kept = tr("שיחות עם שורה מסומנת או עם שם לא יימחקו.", "Conversations with a starred line or a name won’t be deleted.")
                DialogText(if (cutoff != null && list.damagedDates.any { it < cutoff }) {
                    tr("המספר כולל גם קובצי שיחות פגומים שלא מופיעים בהיסטוריה.", "This includes damaged conversation files that don’t appear in History.") + " " + kept
                } else kept)
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        pendingRetentionValue = null
                        keepFor(choice)
                    },
                ) { Text(tr("למחוק ולהמשיך כך", "Delete and continue this way"), color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { pendingRetentionValue = null }) { Text(tr("ביטול", "Cancel")) } },
        )
    }
    pendingDeletion?.let { session ->
        AlertDialog(
            onDismissRequest = { pendingDeletionID = null },
            title = { Text(tr("למחוק את השיחה הזו?", "Delete this conversation?")) },
            text = {
                val name = session.title ?: CaptionLayout.directed(session.preview, session.languageCode(languageCode))
                DialogText(name + "\n\n" + HistoryTexts.separateClipsNote())
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        pendingDeletionID = null
                        deleting { conversations.delete(session.id) }
                    },
                ) { Text(tr("מחיקה", "Delete"), color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { pendingDeletionID = null }) { Text(tr("ביטול", "Cancel")) } },
        )
    }
    if (confirmingDeleteAll && canDeleteAll) {
        AlertDialog(
            onDismissRequest = { confirmingDeleteAll = false },
            title = { Text(tr("למחוק את כל השיחות השמורות?", "Delete all saved conversations?")) },
            text = { DialogText(HistoryTexts.deleteAllMessage(list?.unreadable ?: 0)) },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirmingDeleteAll = false
                        deleting { conversations.deleteAll() }
                    },
                ) { Text(tr("מחיקת הכול", "Delete all"), color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { confirmingDeleteAll = false }) { Text(tr("ביטול", "Cancel")) } },
        )
    }
    if (deleteFailed) DeletionFailed(onClose = { deleteFailed = false })
}

private class HistoryList(
    val revision: Int,
    val query: String,
    val summaries: List<TranscriptSessionSummary>,
    val unreadable: Int,
    val damagedDates: List<Double>?,
    val now: Double,
    val size: String,
    val hasDeletableItems: Boolean,
    val onThisDate: List<TranscriptSessionSummary>,
    val expiryFailed: StateFlow<Boolean>,
)

@Composable
internal fun HistorySearchIllustration(sweep: State<Float>?) {
    val ink = MaterialTheme.colorScheme.primary
    val factor = if (shortHistoryWindow()) 0.65f else 1f
    Canvas(Modifier.size(112.dp * factor, 76.dp * factor)) {
        val unit = minOf(size.width / 112f, size.height / 76f)
        val travel = sweep?.value ?: 1f
        val lens = Offset(46f + 28f * travel, 31f + 8f * travel) * unit
        scale(scaleX = if (layoutDirection == LayoutDirection.Rtl) -1f else 1f, scaleY = 1f) {
            drawLine(ink.copy(alpha = 0.66f), Offset(11.5f, 15.5f) * unit, Offset(76.5f, 15.5f) * unit, 11f * unit, StrokeCap.Round)
            drawLine(ink.copy(alpha = 0.34f), Offset(11.5f, 35.5f) * unit, Offset(56.5f, 35.5f) * unit, 11f * unit, StrokeCap.Round)
            drawLine(ink, lens + Offset(13f, 13f) * unit, lens + Offset(29f, 29f) * unit, 9f * unit, StrokeCap.Round)
            drawCircle(ink, 22f * unit, lens)
            drawCircle(NUMBER_YELLOW, 17f * unit, lens)
            drawArc(
                Color.White, 195f, 58f, useCenter = false,
                topLeft = lens - Offset(11f, 11f) * unit,
                size = Size(22f * unit, 22f * unit),
                style = Stroke(width = 3f * unit, cap = StrokeCap.Round),
            )
        }
    }
}

/** The people most often in these conversations; a tap shows only the conversations with that person, a second tap everyone again. */
@Composable
private fun SpeakerFilterChips(names: List<String>, chosen: String?, onChoose: (String) -> Unit) {
    val scroll = rememberScrollState()
    LaunchedEffect(chosen) { if (chosen != null) scroll.scrollTo(0) }
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        val chipWidth = maxWidth
        Row(
            modifier = Modifier.fillMaxWidth().horizontalScroll(scroll),
            horizontalArrangement = Arrangement.spacedBy(OzenSpacing.Unit),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            for (name in names) key(name) {
                FilterChip(
                    selected = name == chosen,
                    border = null,
                    colors = androidx.compose.material3.FilterChipDefaults.filterChipColors(
                        containerColor = MaterialTheme.colorScheme.surfaceContainer,
                        selectedContainerColor = MaterialTheme.colorScheme.primaryContainer,
                    ),
                    onClick = { onChoose(name) },
                    label = { Text(name) },
                    shape = MaterialTheme.shapes.extraLarge,
                    leadingIcon = if (name == chosen) { { Icon(Icons.Rounded.Check, contentDescription = null, modifier = Modifier.size(18.dp)) } } else null,
                    modifier = Modifier.testTag("speakerChip:$name").widthIn(max = chipWidth).heightIn(min = OzenSpacing.MinTouch),
                )
            }
        }
    }
}

/**
 * The iPhone's "On this date in earlier years": a year-old conversation
 * with the same person, surfaced without her having to remember it
 * happened. Its rows are also listed under their own day further down,
 * which this tag tells apart.
 */
internal const val ON_THIS_DATE = "onThisDate"
internal const val SPEAKER_SHARE = "speakerShare:"

@Composable
private fun SearchField(query: String, onChange: (String) -> Unit) {
    val keyboard = LocalSoftwareKeyboardController.current
    var focused by remember { mutableStateOf(false) }
    val shape = RoundedCornerShape(18.dp)
    TextField(
        textStyle = MaterialTheme.typography.bodyLarge.copy(textDirection = fieldDirection()),
        value = query,
        onValueChange = onChange,
        label = { Text(tr("חיפוש במה שנאמר", "Search what was said"), style = MaterialTheme.typography.bodyLarge.copy(textDirection = fieldDirection())) },
        leadingIcon = { Icon(Icons.Rounded.Search, contentDescription = null) },
        trailingIcon = if (query.isNotEmpty()) {
            {
                val clear = tr("ניקוי", "Clear")
                IconButton(onClick = { onChange("") }, modifier = Modifier.size(50.dp).semantics { contentDescription = clear }) {
                    Icon(Icons.Rounded.Close, contentDescription = null)
                }
            }
        } else {
            null
        },
        singleLine = true,
        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
        keyboardActions = KeyboardActions(onSearch = { keyboard?.hide() }),
        shape = shape,
        colors = TextFieldDefaults.colors(
            focusedLeadingIconColor = MaterialTheme.colorScheme.primary,
            focusedContainerColor = MaterialTheme.colorScheme.surfaceContainer,
            unfocusedContainerColor = MaterialTheme.colorScheme.surfaceContainer,
            focusedIndicatorColor = Color.Transparent,
            unfocusedIndicatorColor = Color.Transparent,
        ),
        modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp)
            .onFocusChanged { focused = it.isFocused }
            .then(if (focused) Modifier.border(2.dp, MaterialTheme.colorScheme.primary, shape) else Modifier),
    )
}

/** Below the conversations: whether to save, for how long, and where it is kept. */
@Composable
private fun SavingSection(
    saving: Boolean,
    retention: HistoryRetention,
    size: String,
    onSaving: (Boolean) -> Unit,
    onRetention: ((HistoryRetention) -> Unit)?,
    onShareAll: (() -> Unit)?,
) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        var choosing by remember { mutableStateOf(false) }
        SettingsGroup {
            item { SettingSwitchRow(tr("שמירת שיחות", "Save conversations"), checked = saving, onCheckedChange = onSaving) }
            item {
                Box {
                    SettingRow(
                        tr("מחיקה אוטומטית", "Automatic deletion"),
                        enabled = onRetention != null,
                        onClick = { choosing = true },
                        trailing = { TrailingValue(HistoryTexts.name(retention)) },
                    )
                    DropdownMenu(expanded = choosing, onDismissRequest = { choosing = false }) {
                        HistoryRetention.entries.forEach { choice ->
                            DropdownMenuItem(
                                modifier = Modifier.semantics { selected = choice == retention },
                                text = { Text(HistoryTexts.name(choice)) },
                                onClick = {
                                    choosing = false
                                    if (choice != retention) onRetention?.invoke(choice)
                                },
                            )
                        }
                    }
                }
            }
            // Here and not beside "Delete all": at the biggest text on a small phone the top bar
            // had no room for both, and Close was squeezed out.
            if (onShareAll != null) item { SettingRow(tr("שיתוף כל השיחות", "Share all conversations"), onClick = onShareAll) }
        }
        GroupFootnote(HistoryTexts.savingFooter(saving, size, retention))
    }
}

@Composable
private fun ConversationRowView(
    row: ConversationRow,
    onOpen: () -> Unit,
    onDelete: () -> Unit,
    first: Boolean = true,
    last: Boolean = true,
    isSearchResult: Boolean = false,
    sweep: State<Float>? = null,
) {
    val delete = tr("מחיקה", "Delete")
    var menu by remember { mutableStateOf(false) }
    Box {
        ConversationRowContent(row, first, last, isSearchResult, sweep, onOpen, onHold = { menu = true }, actions = listOf(CustomAccessibilityAction(delete) { onDelete(); true }))
        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
            DropdownMenuItem(text = { Text(delete) }, onClick = { menu = false; onDelete() })
        }
    }
}

@Composable
private fun Modifier.historyMatch(sweep: State<Float>?): Modifier {
    val light = onLightScreen()
    return drawBehind {
        val reveal = ((sweep?.value ?: 1f) * 1.4f).coerceAtMost(1f)
        if (reveal == 1f) {
            drawKeywordField(light)
        } else {
            val gap = OzenSpacing.Unit.toPx()
            val width = (size.width + 2 * gap) * reveal
            val x = if (layoutDirection == LayoutDirection.Rtl) size.width + gap - width else -gap
            clipRect(x, -gap, x + width, size.height + gap) { drawKeywordField(light) }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ConversationRowContent(
    row: ConversationRow,
    first: Boolean,
    last: Boolean,
    isSearchResult: Boolean,
    sweep: State<Float>?,
    onOpen: () -> Unit,
    onHold: () -> Unit,
    actions: List<CustomAccessibilityAction>,
) {
    val colors = MaterialTheme.colorScheme
    val type = MaterialTheme.typography
    val top = if (first) 22.dp else 0.dp
    val bottom = if (last) 22.dp else 0.dp
    Surface(shape = RoundedCornerShape(top, top, bottom, bottom), color = colors.surfaceContainer, modifier = Modifier.fillMaxWidth()) {
        if (!first) androidx.compose.material3.HorizontalDivider(Modifier.padding(horizontal = 16.dp), color = colors.outlineVariant)
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .onHold(onHold)
                .clickable(role = Role.Button, onClick = onOpen)
                .semantics { customActions = actions }
                .padding(horizontal = OzenSpacing.Page, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit),
        ) {
            ConversationHeading(row)
            if (row.preview.isNotBlank()) LineDirection(row.previewRightToLeft) {
                val words = if (row.title == null && row.speakers == null) type.titleMedium else type.bodyLarge
                Box(Modifier.fillMaxWidth()) {
                    Text(
                        CaptionSpeechText.line(row.preview, row.preview, row.previewLanguage),
                        modifier = if (isSearchResult) Modifier.historyMatch(sweep) else Modifier,
                        maxLines = if (isSearchResult || LocalDensity.current.fontScale >= 1.3f) Int.MAX_VALUE else 2,
                        overflow = TextOverflow.Ellipsis,
                        color = if (isSearchResult || row.title == null && row.speakers == null) colors.onSurface else colors.onSurfaceVariant,
                        style = if (isSearchResult) words.copy(fontWeight = FontWeight.SemiBold) else words,
                    )
                }
            }
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(OzenSpacing.Unit)) {
                FlowRow(
                    modifier = Modifier.weight(1f),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                    itemVerticalAlignment = Alignment.CenterVertically,
                ) {
                    row.duration?.let { Text(it, style = type.bodyMedium, color = colors.onSurfaceVariant) }
                    Text(row.lines, style = type.bodyMedium, color = colors.onSurfaceVariant)
                }
                Chevron()
            }
        }
    }
}

/**
 * One saved conversation read back; the one still being captioned is read
 * again every twenty seconds, as it keeps growing on disk. Opened from a
 * search, it opens at the first line that matched, the matching lines are
 * marked, and a button steps through them, as on the iPhone. Share sends
 * it as text, with the lines that may have been misheard saying so in
 * words while the caption screen marks them. A name given here shows in
 * the list and is found by search. With no search, the button steps
 * through the starred lines instead. Opened from a caption line held on
 * the caption screen, it opens at that line.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun ConversationScreen(
    conversations: SavedConversations,
    id: UUID,
    query: String,
    marksUncertain: Boolean,
    emphasizeNumbers: Boolean,
    captionSize: Double,
    onClose: () -> Unit,
    line: UUID? = null,
    languageCode: String,
    workOutExtras: suspend (TranscriptSessionRecord) -> ConversationExtras = { record ->
        withContext(Dispatchers.Default) { ConversationExtras.of(record, query, languageCode) }
    },
) {
    BackHandler(onBack = onClose)
    DisposableEffect(id) {
        conversations.opened(id)
        onDispose { conversations.doneWith(id) }
    }
    var loaded by remember(id, query) { mutableStateOf<OpenConversation?>(null) }
    val list = rememberLazyListState()
    // The list restores the reading position. Jumping to the original
    // target again on rotation would also announce it a second time.
    var initialJumpDone by rememberSaveable(id, query, line) { mutableStateOf(false) }
    var selectedLine by rememberSaveable(id, query, line) { mutableStateOf<UUID?>(null) }
    var announceArrival by rememberSaveable(id, query, line) { mutableStateOf(false) }
    var arrived by remember(id, query, line) { mutableStateOf<UUID?>(null) }
    val marking = rememberCoroutineScope()
    // A new mark ends the one before it, which would otherwise take the new
    // one away early.
    var arrival by remember { mutableStateOf<Job?>(null) }
    // The summary and the numbers go in above the lines (see placeForExtras).
    // The list is touched once a finger has been on it, it has scrolled or
    // jumped, or the screen reader is on something in it.
    var touched by rememberSaveable { mutableStateOf(false) }
    // Kept with the list's saved place, which counts these rows only if they
    // were in when it was saved.
    var extrasIn by rememberSaveable { mutableStateOf(false) }
    var listOnScreen by remember { mutableStateOf(Rect.Zero) }
    val view = LocalView.current
    LaunchedEffect(list) {
        snapshotFlow { list.isScrollInProgress || list.firstVisibleItemIndex > 0 || list.firstVisibleItemScrollOffset > 0 }
            .collect { if (it) touched = true }
    }
    fun makeRoom(into: OpenConversation, extras: ConversationExtras) {
        val visible = list.layoutInfo.visibleItemsInfo.map { RowOnScreen(it.key, it.index, it.offset, it.size) }
        val reader = screenReaderPlace(view)?.takeIf { listOnScreen.contains(it) }
        val focused = reader?.let { at -> visible.firstOrNull { at.y - listOnScreen.top < it.offset + it.height }?.key }
        val untouched = !touched && reader == null && line == null && into.matches.isEmpty() && !list.isScrollInProgress
        val nameGone = loaded?.record?.title != null && into.record?.title == null
        placeForExtras(extras.rows, untouched, focused, visible, nameGone)?.let { list.requestScrollToItem(it.index, it.offset) }
    }
    // Read again, the button stays on the line it showed while that is
    // still one of them; otherwise its next tap starts from the first.
    fun show(now: OpenConversation) {
        val before = loaded
        if (now.matchesAreAll && selectedLine != null && selectedLine !in now.matches && selectedLine !in now.starred) selectedLine = null
        // Read again before the first reading's summary was ready.
        val extras = now.extras
        if (before?.record != null && before.extras == null && extras != null) makeRoom(now, extras)
        loaded = now
        if (now.extras != null) extrasIn = true
    }
    // Null when the file is there but can't be read just now, and the screen
    // keeps what it shows. Read as no conversation, the open one turned into
    // "Conversation not found" after a star or a name it refused, and there
    // was nothing left to try again from without leaving it.
    fun readAgain(): OpenConversation? = try {
        OpenConversation.of(conversations.load(id), query, marksUncertain, languageCode, withExtras = true)
    } catch (_: IOException) {
        null
    }
    // Each reading is numbered as it reads the file, and one is shown only
    // when no reading that read the file after it has been shown. Shown as
    // each came back, a reading of the file made just before a star, a name
    // or a fix was saved could come back after that change's own reading:
    // the star went away (and the next tap starred the line again), or the
    // name or the fix seemed to vanish, until the next reading. Numbered as
    // each began, one begun later that read the file first, before a star
    // was saved, could come back after one that waited for a free thread and
    // read the star, and take it away again. A change that can't be read
    // back just now is read again every few seconds, by one reading at a
    // time: the newest change's takes the place of the one before it, which
    // each tap of a star while the file stayed unreadable added to.
    val rereads = remember { HistoryRereads() }
    suspend fun readBack(reads: () -> Unit) = readWithLinesPrepared<OpenConversation>({ it.lines }) {
        reads()
        readAgain()
    }
    // Opened while its file is there but can't be read just now, the screen
    // says so and reads it again every few seconds until it reads, as shown
    // or as gone; Try again reads it at once. Taken for no conversation, it
    // said "Conversation not found", as if it had been deleted, and one no
    // longer being captioned is never read again.
    var cantRead by remember { mutableStateOf(false) }
    var readTries by remember { mutableIntStateOf(0) }
    val context = LocalContext.current
    LaunchedEffect(id, query, line, marksUncertain, readTries) {
        while (true) {
            // Read again and not read just now, the screen keeps what it
            // shows. It went back to what it showed as the reading began,
            // and a name, star or fix shown meanwhile went away until the
            // next reading, twenty seconds later.
            val now = if (loaded != null) {
                var newer: OpenConversation? = null
                rereads.read({ readBack(it) }) { newer = it }
                newer
            } else {
                // The lines first, unless the screen comes back, as after the
                // phone turned, to a place counted with the summary in.
                val together = extrasIn
                HistoryReadRetry.untilRead(unreadable = { cantRead = true }) {
                    HistoryStars.read { OpenConversation.of(conversations.load(id), query, marksUncertain, languageCode, withExtras = together) }
                }
            }
            if (now != null) {
                cantRead = false
                show(now)
                val firstMatch = now.matches.firstOrNull()
                if (!initialJumpDone && firstMatch != null) {
                    withFrameNanos {}
                    list.scrollToItem(now.headerItems + now.indexOfLine(firstMatch).coerceAtLeast(0))
                    initialJumpDone = true
                    selectedLine = firstMatch
                }
                val held = now.indexOfLine(line)
                if (!initialJumpDone && held >= 0) {
                    withFrameNanos {}
                    list.scrollToItem(now.headerItems + held)
                    initialJumpDone = true
                    selectedLine = line?.takeIf { it in now.starred }
                    announceArrival = true
                    arrival?.cancel()
                    arrival = marking.launch {
                        arrived = line
                        delay(2_000)
                        arrived = null
                    }
                }
                // A turn while a safety alert is speaking can interrupt the
                // wait. Finish the announcement without scrolling again.
                if (announceArrival && held >= 0) {
                    AnnouncementHold.waitOut {
                        if (!announceArrival) return@waitOut null
                        announceArrival = false
                        ScreenReader.saidLine(context, now.lines[held])
                    }
                }
            }
            if (!conversations.isCurrent(id)) break
            delay(20_000)
        }
    }
    // Once the conversation is on screen, its summary and numbers are worked
    // out, then the rest of its lines are prepared, all off the main thread,
    // so scrolling seldom has to; one read again comes
    // with them all prepared already (see readBack). Keyed by the reading,
    // not by its list of lines: comparing two lists would prepare them all,
    // here on the main thread.
    val reading = loaded
    LaunchedEffect(reading) {
        if (reading == null) return@LaunchedEffect
        withFrameNanos {}
        val shownRecord = reading.record
        if (shownRecord != null && !reading.matchesAreAll) {
            val all = withContext(Dispatchers.Default) { TranscriptHistoryStore.matchingSegmentIDs(shownRecord, query) { isActive } }
            if (all != null) reading.findAllMatches(all)
        }
        if (shownRecord != null && reading.extras == null) {
            val extras = workOutExtras(shownRecord)
            // Read again meanwhile, the newer reading has its own.
            if (loaded === reading) makeRoom(reading, extras)
            reading.extras = extras
            extrasIn = true
        }
        withContext(Dispatchers.Default) { SavedLine.prepareAhead(reading.lines) { isActive } }
    }
    val scope = rememberCoroutineScope()
    // Each jump says where it landed, as one from the caption screen does:
    // the line is read out and marked for a moment. A jump only scrolled,
    // so a line near the end, or in a short conversation, hardly moved the
    // list and looked like nothing had happened, and the screen reader
    // stayed on the button or lost its place with the numbers row.
    fun jumpTo(shown: OpenConversation, target: UUID) {
        val index = shown.indexOfLine(target)
        if (index < 0) return
        announceArrival = false
        touched = true
        scope.launch {
            list.scrollToItem(shown.headerItems + index)
            // A safety alert said a moment ago is not cut off: the line waits
            // out its hold, as the caption screen's announcements do.
            AnnouncementHold.waitOut { ScreenReader.saidLine(context, shown.lines[index]) }
        }
        arrival?.cancel()
        arrival = marking.launch {
            arrived = target
            delay(2_000)
            arrived = null
        }
    }
    var confirmingDelete by rememberSaveable { mutableStateOf(false) }
    val deletes = remember { HistoryDeletes(log = conversations::noteDeleteFailure) }
    var deleteFailed by rememberSaveable { mutableStateOf(false) }
    var naming by rememberSaveable { mutableStateOf<String?>(null) }
    val record = loaded?.record
    var fixingID by rememberSaveable { mutableStateOf<String?>(null) }
    // The words the line had when the dialog opened, as the caption screen
    // and the iPhone keep them: the conversation still being captioned is
    // read again every twenty seconds, and its newest line, saved while it
    // is still being said, can come back with fewer words.
    var fixingText by rememberSaveable { mutableStateOf("") }
    var fixRefusal by rememberSaveable { mutableStateOf<WordFixResult?>(null) }
    // Each opening of the dialog is its own, and a fix answers only the one
    // it was saved from. A fix still being saved when its dialog closed
    // answered whatever dialog was open when it was done: another line's
    // showed its "try again", the same line's opened again was closed, and
    // Save did nothing in either until it was done.
    // The opening outlives the phone turning, and so does its fix's answer:
    // a fix still being saved as the screen went answered no one, and its
    // dialog opened again on the new screen even when the fix went through.
    var fixOpening by rememberSaveable { mutableStateOf("") }
    var fixSaving by remember { mutableStateOf<String?>(null) }
    // A star refused after the phone turned is said on the screen that took
    // this one's place: the refusal came back to the screen that had gone.
    val starScreen = rememberSaveable { UUID.randomUUID().toString() }
    val refusedStars by HistoryStars.refused.collectAsState()
    var nameRefused by rememberSaveable { mutableStateOf(false) }
    suspend fun answered(opening: String, answer: Deferred<WordFixResult>) {
        val result = answer.await()
        // Read again through show(), here on the main thread:
        // set straight from the reading, a fix of the word
        // searched for left the button on a match that was
        // gone, "Next match (3 of 2)".
        val readBackNow = result != WordFixResult.Saved || rereads.read({ readBack(it) }) { show(it) }
        if (fixSaving == opening) fixSaving = null
        if (fixOpening == opening && fixingID != null) {
            if (result == WordFixResult.Saved) {
                fixingID = null
                // Said once the fix is known to have gone through,
                // as the dialog closes. Said as it closed, the
                // dialog going away while the fix was still being
                // saved, as when the phone turns, said "Line
                // fixed" before anything was known.
                ScreenReader.said(context, tr("השורה תוקנה", "Line fixed"))
            } else {
                fixRefusal = result
            }
        }
        // The answer is let go only once this screen has acted on it:
        // taken before the reading above, it was lost with the screen
        // when the phone turned meanwhile, and the new screen opened
        // the dialog again, where Save could apply the fix twice.
        HistoryFixes.done(opening)
        // Not read back just now, a fix in a conversation no
        // longer being captioned kept its old words on the
        // screen until it was opened again.
        if (!readBackNow) rereads.readAgainSoon(load = { readBack(it) }) { show(it) }
    }
    LaunchedEffect(fixOpening) {
        HistoryFixes.pending(fixOpening)?.let {
            fixSaving = fixOpening
            answered(fixOpening, it)
        }
    }
    val fixingLine = fixingID?.let { wanted -> loaded?.let { it.lines.getOrNull(it.indexOfLine(UUID.fromString(wanted))) } }
    fixingLine?.let { line ->
        FixWordDialog(
            fixingText,
            languageCode = line.languageCode,
            fixes = conversations.wordFixes(),
            refusal = fixRefusal,
            onSave = { heard, written, everyTime ->
                val opening = fixOpening
                if (fixSaving != opening) {
                    fixSaving = opening
                    fixRefusal = null
                    val answer = HistoryFixes.start(opening) {
                        conversations.fixLine(id, line.id, heard, written).also {
                            if (it == WordFixResult.Saved) conversations.saveWordFix(heard, written, everyTime)
                        }
                    }
                    marking.launch { answered(opening, answer) }
                }
            },
            onDismiss = { fixingID = null; fixRefusal = null },
        )
    }
    Screen(title = tr("שיחה", "Conversation"), close = tr("חזרה", "Back"), onClose = onClose) {
        val shown = loaded
        when {
            shown == null && cantRead -> EmptyState(
                Icons.Rounded.History,
                tr("אי אפשר לקרוא את השיחה כרגע", "The conversation can’t be read just now"),
                tr("השיחה עדיין שמורה בטלפון. מנסים שוב בעוד כמה שניות.", "It’s still saved on the phone. Trying again in a few seconds."),
            ) {
                TonalButton(tr("נסו שוב", "Try again"), onClick = { readTries++ }, icon = Icons.Rounded.Refresh)
            }
            shown == null -> LoadingNote()
            shown.record == null -> Text(tr("השיחה לא נמצאה", "Conversation not found"), color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(vertical = 24.dp))
            else -> {
                val matched = shown.matches.toSet()
                BoxWithConstraints(Modifier.fillMaxSize()) {
                    val room = maxHeight
                    val largeText = LocalDensity.current.fontScale >= 1.3f
                    val shortWindow = shortHistoryWindow()
                    val compact = shortWindow || room < 480.dp || maxWidth < 300.dp
                    val rowWidth = constraints.maxWidth
                    Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit)) {
                        // Held above the lines, unlike the name: opened at a line far
                        // down, the conversation can still be shared, named or deleted,
                        // and each jump goes on from where the last one left the list.
                        // Keep jumps and sharing in view. Long translations can
                        // still wrap, without pushing the transcript offscreen.
                        val actionsScroll = rememberScrollState()
                        FlowRow(
                            modifier = Modifier.fillMaxWidth().heightIn(max = if (largeText) room / 2 else room / 3)
                                .fadeWhenMoreBelow(actionsScroll).verticalScroll(actionsScroll),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            // Navigation comes first so that it stays in reach when the action rows scroll.
                            if (shown.matches.size > 1) {
                                val current = shown.matches.indexOf(selectedLine).takeIf { it >= 0 }
                                ConversationJumps(
                                    Icons.Rounded.KeyboardArrowDown,
                                    SearchMatches.nextTitle(current ?: 0, shown.matches.size),
                                    tr("התוצאה הקודמת", "Previous match"),
                                ) { backwards ->
                                    val next = SearchMatches.step(current, shown.matches.size, backwards)
                                    val target = shown.matches[next]
                                    selectedLine = target
                                    jumpTo(shown, target)
                                }
                            }
                            if (shown.starred.isNotEmpty()) {
                                val starAt = shown.starred.indexOf(selectedLine).takeIf { it >= 0 }
                                val title = SearchMatches.starredTitle(starAt ?: 0, shown.starred.size, starAt != null)
                                val countOnly = compact && shown.starred.size == 1 && shown.matches.size <= 1 &&
                                    needsShortStarLabel(title, rowWidth)
                                ConversationJumps(
                                    Icons.Rounded.Star,
                                    title,
                                    if (shown.starred.size > 1) tr("השורה המסומנת הקודמת", "Previous starred line") else null,
                                    shortLabel = if (countOnly) shown.starred.size.toString() else null,
                                ) { backwards ->
                                    val next = SearchMatches.step(starAt, shown.starred.size, backwards)
                                    val target = shown.starred[next]
                                    selectedLine = target
                                    jumpTo(shown, target)
                                }
                            }
                            ActionChip(Icons.Rounded.Share, tr("שיתוף", "Share"), onClick = { scope.launch { shareOrSayFull(context) { shareSheet(context, shown.record, marksUncertain, languageCode) } } })
                            ConversationActions(
                                compact = true,
                                onSubtitles = { scope.launch { shareOrSayFull(context) { subtitlesShareSheet(context, shown.record, languageCode) } } },
                                onName = { naming = shown.record.title ?: "" },
                                onDelete = { confirmingDelete = true },
                            )
                        }
                        LazyColumn(
                            state = list,
                            modifier = Modifier.weight(1f).fillMaxWidth().imePadding()
                                .onGloballyPositioned { listOnScreen = Rect(it.positionOnScreen(), it.size.toSize()) }
                                .pointerInput(Unit) {
                                    awaitEachGesture {
                                        awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                                        touched = true
                                    }
                                },
                            contentPadding = PaddingValues(bottom = 24.dp),
                            verticalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            // Its name scrolls away with the lines: held above them, a
                            // long name at the largest text took half the screen and left
                            // the lines a strip.
                            shown.record.title?.let { name ->
                                item(key = "name") {
                                    Text(name, style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold, modifier = Modifier.padding(horizontal = 6.dp).semantics { heading() })
                                }
                            }
                            // Read here, in the list's own content, so a jump counting
                            // them and the list that holds them agree.
                            val extras = shown.extras
                            extras?.stats?.let { stats -> item(key = "summary") { SummarySection(stats, shown.slots) } }
                            val numbers = extras?.numbers
                            if (numbers != null) {
                                item(key = "numbers") {
                                    NumbersSection(numbers, languageOf = { shown.record.languageCode(it, languageCode) }, isUncertain = { marksUncertain && CaptionConfidence.isUncertain(it, shown.record.engine, shown.record.modelVariant) }) { said ->
                                        jumpTo(shown, said.id)
                                    }
                                }
                            }
                            item(key = "when") {
                                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                    SectionHeader(conversationHeading(shown.record.startedAt, now = System.currentTimeMillis() / 1_000.0, utcOffsetSeconds = shown.record.utcOffsetSeconds))
                                    if (!shortWindow) SavedLineTip()
                                }
                            }
                            if (shown.record.cutShort) {
                                item(key = "cut-short") {
                                    Text(
                                        TranscriptSessionRecord.cutShortNote,
                                        style = MaterialTheme.typography.bodyMedium,
                                        modifier = Modifier.padding(horizontal = 16.dp).testTag("history-cut-short"),
                                    )
                                }
                            }
                            // Keyed from the record: the list asks for the keys of a
                            // couple of hundred lines around the ones it shows.
                            items(shown.lines.size, key = { shown.record.segments[it].id.toString() }) { index ->
                                val line = shown.lines[index]
                                SavedLineView(line, isMatch = line.id in matched, arrived = line.id == arrived, emphasizeNumbers = emphasizeNumbers, captionSize = captionSize, onFix = { fixOpening = UUID.randomUUID().toString(); fixingID = line.id.toString(); fixingText = line.text; fixRefusal = null }) {
                                    // A star is saved off the main thread: on a phone slow
                                    // to write, saved on it, the screen froze until the
                                    // conversation was written, and a write that stuck could
                                    // close the app as not responding. One at a time, as the
                                    // main thread took them: a star the phone can't save is
                                    // taken back to what the line had before it, which would
                                    // undo a second star of the line begun meanwhile. The
                                    // app keeps their turns, not this screen: one waiting as
                                    // the screen went (the phone turned) was never given.
                                    scope.launch {
                                        HistoryStars.star(starScreen) { conversations.toggleStar(id, line.id) }
                                        rereads.afterChange(load = { readBack(it) }) { show(it) }
                                    }
                                }
                            }
                            item(key = "source") {
                                if (shortWindow) SavedLineTip()
                                Text(shown.record.sourceLine, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(horizontal = 16.dp))
                            }
                        }
                    }
                }
            }
        }
    }
    naming?.let { draft ->
        AlertDialog(
            onDismissRequest = { naming = null },
            title = { Text(tr("שם השיחה", "Conversation name")) },
            text = {
                Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text(tr("השם יופיע ברשימת השיחות, ואפשר יהיה לחפש לפיו.", "The name will appear in the conversations list, and you’ll be able to search by it."))
                    OutlinedTextField(
                        value = draft,
                        onValueChange = { naming = it },
                        placeholder = { Text(tr("למשל: ביקור אצל הרופא", "For example: doctor’s visit")) },
                        singleLine = true,
                    )
                }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        naming = null
                        scope.launch {
                            if (!withContext(Dispatchers.IO) { conversations.rename(id, draft) }) nameRefused = true
                            rereads.afterChange(load = { readBack(it) }) { show(it) }
                        }
                    },
                ) { Text(tr("שמירה", "Save")) }
            },
            dismissButton = { TextButton(onClick = { naming = null }) { Text(tr("ביטול", "Cancel")) } },
        )
    }
    if (confirmingDelete) {
        AlertDialog(
            onDismissRequest = { confirmingDelete = false },
            title = { Text(tr("למחוק את השיחה הזו?", "Delete this conversation?")) },
            text = { DialogText(HistoryTexts.separateClipsNote()) },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirmingDelete = false
                        scope.launch {
                            when (val outcome = deletes.run { conversations.delete(id) }) {
                                HistoryDeletes.Outcome.Done -> onClose()
                                HistoryDeletes.Outcome.Failed -> deleteFailed = true
                                HistoryDeletes.Outcome.Ignored -> Unit
                            }
                        }
                    },
                ) { Text(tr("מחיקה", "Delete"), color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { confirmingDelete = false }) { Text(tr("ביטול", "Cancel")) } },
        )
    }
    if (deleteFailed) DeletionFailed(onClose = { deleteFailed = false })
    if (starScreen in refusedStars) StarNotChanged(onClose = { HistoryStars.seen(starScreen) })
    if (nameRefused) NotSavedToHistory(tr("השם לא נשמר", "The name wasn’t saved"), onClose = { nameRefused = false })
}

/** A star History could not save: the line keeps the star it had, as on the iPhone. */
@Composable
internal fun StarNotChanged(onClose: () -> Unit) = NotSavedToHistory(tr("הסימון לא השתנה", "The star wasn’t changed"), onClose)

/** A change History could not save, said as on the iPhone. */
@Composable
internal fun NotSavedToHistory(title: String, onClose: () -> Unit) {
    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(title) },
        text = { DialogText(tr("השמירה בהיסטוריה לא עובדת כרגע. אפשר לנסות שוב עוד רגע.", "Saving to History isn’t working right now. Try again in a moment.")) },
        confirmButton = { TextButton(onClick = onClose) { Text(tr("סגירה", "Close")) } },
    )
}

private fun deletionFailedTitle() = tr("המחיקה נכשלה", "Deletion failed")

private fun deletionFailedMessage() = tr(
    "מה שלא נמחק עדיין שמור בטלפון. אפשר לנסות שוב.",
    "What wasn’t deleted is still saved on the phone. You can try again.",
)

@Composable
private fun ExpiryFailedNotice() {
    Column(
        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp)
            .semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite },
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Text(deletionFailedTitle(), style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.error)
        Text(deletionFailedMessage(), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.error)
    }
}

@Composable
internal fun DeletionFailed(onClose: () -> Unit) {
    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(deletionFailedTitle()) },
        text = { DialogText(deletionFailedMessage()) },
        confirmButton = { TextButton(onClick = onClose) { Text(tr("סגירה", "Close")) } },
    )
}

// A lone star joins Share and More. Keep the full title whenever all three chips fit.
@Composable
private fun needsShortStarLabel(title: String, rowWidth: Int): Boolean {
    val measurer = rememberTextMeasurer()
    val style = MaterialTheme.typography.labelLarge
    val labels = listOf(title, tr("שיתוף", "Share"), tr("עוד", "More"))
    val words = labels.sumOf { measurer.measure(it, style, softWrap = false).size.width }
    // Each leading-icon chip adds 32 dp of horizontal padding. The row has two 8 dp gaps.
    val chip = AssistChipDefaults.IconSize + 32.dp
    return words + with(LocalDensity.current) { 3 * chip.roundToPx() + 2 * 8.dp.roundToPx() } > rowWidth
}

@Composable
private fun ConversationJumps(icon: ImageVector, next: String, previous: String?, shortLabel: String? = null, step: (Boolean) -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        if (previous != null) {
            IconButton(onClick = { step(true) }, modifier = Modifier.size(48.dp)) {
                Icon(Icons.Rounded.KeyboardArrowUp, contentDescription = previous)
            }
        }
        ActionChip(icon, next, prominent = true, onClick = { step(false) }, shortLabel = shortLabel)
    }
}

@Composable
internal fun ConversationActions(compact: Boolean, onSubtitles: () -> Unit, onName: () -> Unit, onDelete: () -> Unit) {
    val subtitles = tr("שיתוף ככתוביות (SRT)", "Share as subtitles (.srt)")
    val name = tr("מתן שם לשיחה", "Name this conversation")
    val delete = tr("מחיקה", "Delete")
    val error = MaterialTheme.colorScheme.error
    if (!compact) {
        ActionChip(Icons.Rounded.Subtitles, subtitles, onClick = onSubtitles)
        ActionChip(Icons.Rounded.Edit, name, onClick = onName)
        ActionChip(Icons.Rounded.Delete, delete, onClick = onDelete, colour = error)
        return
    }
    var expanded by remember { mutableStateOf(false) }
    Box {
        ActionChip(Icons.Rounded.MoreHoriz, tr("עוד", "More"), onClick = { expanded = true })
        DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
            DropdownMenuItem(
                modifier = Modifier.semantics { role = Role.Button },
                text = { Text(subtitles) },
                leadingIcon = { Icon(Icons.Rounded.Subtitles, contentDescription = null) },
                onClick = { expanded = false; onSubtitles() },
            )
            DropdownMenuItem(
                modifier = Modifier.semantics { role = Role.Button },
                text = { Text(name) },
                leadingIcon = { Icon(Icons.Rounded.Edit, contentDescription = null) },
                onClick = { expanded = false; onName() },
            )
            DropdownMenuItem(
                modifier = Modifier.semantics { role = Role.Button },
                text = { Text(delete, color = error) },
                leadingIcon = { Icon(Icons.Rounded.Delete, contentDescription = null, tint = error) },
                onClick = { expanded = false; onDelete() },
            )
        }
    }
}

@Composable
private fun ActionChip(
    icon: ImageVector,
    label: String,
    onClick: () -> Unit,
    prominent: Boolean = false,
    shortLabel: String? = null,
    colour: Color = if (prominent) MaterialTheme.colorScheme.onPrimaryContainer else MaterialTheme.colorScheme.onSurface,
) {
    AssistChip(
        onClick = onClick,
        label = {
            Text(
                shortLabel ?: label,
                modifier = if (shortLabel == null) Modifier else Modifier.clearAndSetSemantics { text = AnnotatedString(label) },
                style = LocalTextStyle.current.copy(lineBreak = LineBreak.Heading),
                textAlign = TextAlign.Center,
            )
        },
        leadingIcon = { Icon(icon, contentDescription = null, modifier = Modifier.size(AssistChipDefaults.IconSize)) },
        border = null,
        shape = RoundedCornerShape(16.dp),
        colors = AssistChipDefaults.assistChipColors(
            containerColor = if (prominent) MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.surfaceContainer,
            labelColor = colour,
            leadingIconContentColor = colour,
        ),
        modifier = Modifier.heightIn(min = 48.dp),
    )
}

@Composable
internal fun LoadingNote(icon: ImageVector = Icons.Rounded.History) {
    ProgressState(icon, tr("רק רגע", "Just a moment"), Modifier.padding(top = 48.dp))
}

@Composable
private fun shortHistoryWindow(): Boolean = with(LocalDensity.current) {
    fontScale >= 1.3f || LocalWindowInfo.current.containerSize.height.toDp() < 680.dp
}

@Composable
private fun SavedLineTip() {
    Footnote(tr("לחיצה ארוכה על שורה מאפשרת לסמן אותה כחשובה, להעתיק אותה או לתקן מילה.", "Press and hold a line to mark it as important, copy it or fix a word."))
}

@Composable
private fun HistoryDisclosure(title: String, open: Boolean, toggle: () -> Unit) {
    Surface(shape = MaterialTheme.shapes.large, color = MaterialTheme.colorScheme.surfaceContainer) {
        Row(
            Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = toggle)
                .semantics {
                    heading()
                    if (open) collapse { toggle(); true } else expand { toggle(); true }
                }
                .heightIn(min = 48.dp).padding(horizontal = 16.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text(title, modifier = Modifier.weight(1f), style = MaterialTheme.typography.titleSmall)
            Icon(if (open) Icons.Rounded.KeyboardArrowUp else Icons.Rounded.KeyboardArrowDown, contentDescription = null)
        }
    }
}

@Composable
private fun GroupCard(title: String, foldOnPhone: Boolean = false, content: @Composable ColumnScope.() -> Unit) {
    val compact = shortHistoryWindow() || (foldOnPhone && with(LocalDensity.current) {
        LocalWindowInfo.current.containerSize.width.toDp() < 600.dp
    })
    var open by rememberSaveable { mutableStateOf(false) }
    Surface(shape = MaterialTheme.shapes.large, color = MaterialTheme.colorScheme.surfaceContainer, modifier = Modifier.fillMaxWidth()) {
        Column {
            if (compact) HistoryDisclosure(title, open) { open = !open }
            if (!compact || open) Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                if (!compact) Text(title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold, color = MaterialTheme.colorScheme.onSurface, modifier = Modifier.semantics { heading() })
                content()
            }
        }
    }
}

/**
 * At the top, as on the iPhone: how long and how many words, who said how
 * much, the pace and the turns. Every number is a count or a span between
 * the lines' own times.
 */
@OptIn(ExperimentalLayoutApi::class)
/** The middle, on the display, of what the screen reader is on in this app's window, or null when it is on nothing here. */
private fun screenReaderPlace(view: View): Offset? {
    val node = view.accessibilityNodeProvider?.findFocus(AccessibilityNodeInfo.FOCUS_ACCESSIBILITY) ?: return null
    val bounds = android.graphics.Rect().also(node::getBoundsInScreen)
    return Offset(bounds.exactCenterX(), bounds.exactCenterY())
}

@Composable
private fun SummarySection(stats: ConversationStats, slots: SpeakerColorSlots) {
    GroupCard(tr("סיכום", "Summary"), foldOnPhone = true) {
        Text(stats.hebrewSummary, style = MaterialTheme.typography.titleMedium)
        for (speaker in stats.speakers) {
            val share = stats.wordFraction(speaker)
            Column(modifier = Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                FlowRow(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                    Text(speaker.name, fontWeight = FontWeight.SemiBold)
                    Text(
                        "${ConversationStats.wordsText(speaker.words)} · ${(share * 100).roundToInt()}%",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                LinearProgressIndicator(
                    progress = { share.toFloat() },
                    modifier = Modifier.fillMaxWidth().testTag("$SPEAKER_SHARE${speaker.name}").clearAndSetSemantics {},
                    color = SpeakerColour.of(speaker.clusterID, speaker.name, onLightScreen(), slots.slot(speaker.clusterID, speaker.name)),
                )
            }
        }
        if (stats.wordsPerMinute > 0) SummaryRow(tr("קצב דיבור", "Speaking pace"), ConversationStats.paceText(stats.wordsPerMinute))
        SummaryRow(tr("חילופי דוברים", "Speaker turns"), "${stats.totalTurns}")
        stats.longestTurn?.takeIf { stats.speakers.size > 1 }?.let {
            SummaryRow(tr("הדיבור הארוך ביותר", "Longest turn"), "${it.speakerName} · ${ConversationStats.wordsText(it.words)}")
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun SummaryRow(label: String, value: String) {
    LabelAndValue(
        label = { Text(label) },
        value = { Text(value, color = MaterialTheme.colorScheme.onSurfaceVariant) },
        modifier = Modifier.fillMaxWidth().semantics(mergeDescendants = true) {},
        gap = 16.dp,
    )
}

/** Above the conversation, as on the iPhone: each line with a number in it, a tap away from where it was said. */
@Composable
private fun NumbersSection(numbers: NumbersMentioned, languageOf: (SavedSegment) -> String, isUncertain: (SavedSegment) -> Boolean, onJump: (SavedSegment) -> Unit) {
    val jump = tr("מעבר לשורה בשיחה", "Jump to this line in the conversation")
    val copy = tr("העתקה", "Copy")
    val unsureLabel = tr("ייתכן שלא נשמעה נכון. ", "May not have been heard correctly. ").trim()
    val context = LocalContext.current
    GroupCard(tr("מספרים שנאמרו", "Numbers mentioned")) {
        // As on the iPhone: each copies from a hold or the screen reader, and
        // one that may have been misheard says so, "10:30" or "11:30" being
        // where the doubt matters most.
        for (said in numbers.listed) key(said.id) {
            val unsure = isUncertain(said)
            val copyLine = { context.copySensitiveText(copy, CaptionLayout.copiedText(said.text)) }
            var menu by remember { mutableStateOf(false) }
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .testTag("history-number-shortcut")
                    .clickable(onClickLabel = jump, role = Role.Button) { onJump(said) }
                    .onHold { menu = true }
                    .semantics {
                        customActions = listOf(CustomAccessibilityAction(copy) { copyLine(); true })
                        if (unsure) stateDescription = unsureLabel
                    }
                    .heightIn(min = 48.dp)
                    .padding(vertical = 6.dp),
                verticalArrangement = Arrangement.Center,
            ) {
                DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                    DropdownMenuItem(text = { Text(copy) }, onClick = { menu = false; copyLine() })
                }
                val language = languageOf(said)
                LineDirection(CaptionLayout.readsRightToLeft(said.text, language)) {
                    Column(modifier = Modifier.fillMaxWidth()) {
                        said.speakerName?.takeUnless(TranscriptSessionSummary::isGenericLabel)?.let {
                            Text(it, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                        Row {
                            // The row's state says it once; the mark's own label would say it twice.
                            if (unsure) Box(Modifier.clearAndSetSemantics {}) { UnsureMark(MaterialTheme.typography.bodyLarge.fontSize.value.toDouble(), MaterialTheme.colorScheme.onSurfaceVariant) }
                            Text(
                                captionText(CaptionLayout.directed(said.text, language), emphasizeNumbers = true, numberColor = null, decimalComma = usesDecimalComma(language), languageCode = language),
                                style = MaterialTheme.typography.bodyLarge.copy(textDirection = TextDirection.Content),
                                modifier = Modifier.semantics { CaptionSpeechText.speak(this, said.text, said.text, language, describe = false) },
                            )
                        }
                    }
                }
            }
        }
        numbers.moreText?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant) }
        Text(
            tr("שעות, כמויות ומספרי טלפון מהשיחה. הקישו על שורה כדי לעבור אליה.", "Times, amounts, and phone numbers from the conversation. Tap a line to jump to it."),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}

@Composable
private fun SavedLineView(line: SavedLine, isMatch: Boolean, emphasizeNumbers: Boolean, captionSize: Double, arrived: Boolean = false, onFix: () -> Unit = {}, onStar: () -> Unit) {
    val found = tr("מכילה את מה שחיפשתם", "Contains what you searched for")
    val star = if (line.starred) tr("הסרת הסימון", "Remove the star") else tr("סימון כחשובה", "Mark as important")
    val copy = tr("העתקה", "Copy")
    val fix = tr("תיקון מילה", "Fix a word")
    val context = LocalContext.current
    // A phone number or an address said, to paste somewhere else.
    val copyLine = { context.copySensitiveText(copy, line.copied) }
    val openExternal = rememberOpenExternal()
    val calls = line.phones.mapIndexed { at, phone ->
        CustomAccessibilityAction(tr("להתקשר ל־%1", "Call %1", listOf(line.phonesSpoken.getOrElse(at) { phone.dialable }))) { openExternal(phone.url) }
    }
    var menu by remember { mutableStateOf(false) }
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 10.dp)
            .background(if (isMatch || arrived) foundField() else Color.Transparent, RoundedCornerShape(8.dp))
            // The line a jump landed on is ringed, so it stands out from the
            // other matches, which share its yellow.
            .then(if (arrived) Modifier.border(3.dp, starColour(), RoundedCornerShape(8.dp)) else Modifier)
            .padding(horizontal = 6.dp, vertical = 4.dp)
            .clearAndSetSemantics {
                CaptionSpeechText.speak(this, line.spoken, line.words, line.languageCode)
                if (isMatch) stateDescription = found
                customActions = listOf(
                    CustomAccessibilityAction(star) { onStar(); true },
                    CustomAccessibilityAction(copy) { copyLine(); true },
                    CustomAccessibilityAction(fix) { onFix(); true },
                ) + calls
            }
            .onHold { menu = true },
    ) {
        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
            DropdownMenuItem(text = { Text(star) }, onClick = { menu = false; onStar() })
            DropdownMenuItem(text = { Text(copy) }, onClick = { menu = false; copyLine() })
            DropdownMenuItem(text = { Text(fix) }, onClick = { menu = false; onFix() })
        }
        LineDirection(line.rightToLeft) {
            Column(modifier = Modifier.fillMaxWidth()) {
                line.time?.let { Text(it, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant) }
                line.speaker?.let { Text(it, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.Bold, color = SpeakerColour.of(line.cluster, it, onLightScreen(), line.slot)) }
                val words = savedLineStyle(captionSize)
                val marked = remember(line.id) { MutableTransitionState(line.starred) }
                marked.targetState = line.starred
                val starIcon: (@Composable (Modifier) -> Unit)? = if (marked.isIdle && !line.starred) null else {
                    { modifier -> CaptionStar(marked, starColour(), modifier) }
                }
                Row {
                    if (line.unsure) {
                        UnsureMark(words.fontSize.value.toDouble(), MaterialTheme.colorScheme.onSurfaceVariant, starIcon)
                    } else if (starIcon != null) {
                        val side = with(LocalDensity.current) { words.fontSize.toDp() }
                        starIcon(Modifier.padding(top = side / 4, end = 6.dp).size(side))
                    }
                    Text(captionText(line.text, emphasizeNumbers, numberColor = if (isMatch || arrived) null else starColour(), openPhone = openExternal, decimalComma = usesDecimalComma(line.languageCode), languageCode = line.languageCode), style = words)
                }
            }
        }
    }
}

/** A saved line laid out from the side its own words read from, as on the iPhone, whatever the app's language. */
@Composable
internal fun LineDirection(rightToLeft: Boolean, content: @Composable () -> Unit) =
    CompositionLocalProvider(LocalLayoutDirection provides if (rightToLeft) LayoutDirection.Rtl else LayoutDirection.Ltr, content = content)

/**
 * A finger held still on the line. Watched before the text inside sees the
 * touch: a phone number there takes the touch as its own, so a hold that
 * began on it never opened the menu, and lifting the finger dialed it.
 * Once held, the rest of the touch is kept from the number.
 */
internal fun Modifier.onHold(action: () -> Unit) = pointerInput(Unit) {
    awaitEachGesture {
        val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
        val ended = withTimeoutOrNull(viewConfiguration.longPressTimeoutMillis) {
            while (true) {
                val change = awaitPointerEvent(PointerEventPass.Initial).changes.firstOrNull { it.id == down.id }
                if (change == null || !change.pressed || (change.position - down.position).getDistance() > viewConfiguration.touchSlop) break
            }
        }
        if (ended == null) {
            action()
            do {
                val event = awaitPointerEvent(PointerEventPass.Initial)
                event.changes.forEach { it.consume() }
            } while (event.changes.any { it.pressed })
        }
    }
}

/**
 * A saved line at seven tenths of the captions, as on the iPhone, but never
 * below the body text: with captions turned up for weak eyes, lines read back
 * here stayed at the body size, a quarter of a 64-point caption. Both are
 * compared as drawn, after the phone's own text size, which grows small text
 * more than large text.
 */
@Composable
internal fun savedLineStyle(captionSize: Double): TextStyle {
    val body = MaterialTheme.typography.bodyLarge
    val size = with(LocalDensity.current) {
        DisplayPreferences.savedLineSize(captionSize.sp.toDp().value.toDouble(), body.fontSize.toDp().value.toDouble()).dp.toSp()
    }
    return body.copy(fontSize = size, lineHeight = size * 1.5, fontWeight = FontWeight.Medium)
}

@Composable
internal fun starColour() = starColour(light = MaterialTheme.colorScheme.background.luminance() > 0.5f)

// The iPhone's yellow star, deepened on a light screen to stay visible.
internal fun starColour(light: Boolean) = if (light) Color(0xFF855900) else Color(red = 1f, green = 0.84f, blue = 0.04f)

@Composable
internal fun Screen(title: String, close: String, onClose: () -> Unit, actions: @Composable () -> Unit = {}, content: @Composable ColumnScope.() -> Unit) {
    OzenScreen(title, onClose = onClose, closeLabel = close, actions = { actions() }, scrolls = false, content = content)
}

@Composable
internal fun Heading(text: String) {
    Text(
        text,
        style = MaterialTheme.typography.titleMedium,
        color = MaterialTheme.colorScheme.primary,
        modifier = Modifier.padding(top = 16.dp, bottom = 4.dp).semantics { heading() },
    )
}

// The mark for a line a search found, as on the iPhone: the caption screen's
// highlight yellow drawn solid, so the speaker colours keep their contrast on
// it (colour-contrast.json, found.* rows).
@Composable
private fun foundField() = CaptionColours.highlightField(dark = !onLightScreen()).colour()

/**
 * Android hands the share sheet everything in one message of about a
 * megabyte: a 3,000-line conversation sent as text never reached it, and
 * 8,000 lines closed Ozen. A conversation longer than a chat message takes
 * goes as a text file instead, the last one shared replacing the one before.
 */
private const val LONGEST_SHARED_TEXT = 50_000

/**
 * Makes the share sheet off the main thread and opens it. Writing the file
 * can fail on a full phone, and the exception used to escape the tap's
 * coroutine and close the app: it says the phone is full instead.
 */
internal suspend fun shareOrSayFull(context: Context, sheet: () -> Intent?): Boolean {
    val made = try {
        withContext(Dispatchers.IO) { sheet() }
    } catch (error: IOException) {
        Toast.makeText(context, tr("אין מספיק מקום פנוי בטלפון", "Not enough free space on the phone"), Toast.LENGTH_LONG).show()
        return false
    }
    made?.let(context::startActivity)
    return made != null
}

private fun shareSheet(context: Context, record: TranscriptSessionRecord, marksUncertain: Boolean, languageCode: String): Intent =
    textShareSheet(context, tr("שיחה מתוך אוזן", "Conversation from Ozen"), TranscriptHistoryStore.exportText(record, ::localOffset, marksUncertain, usesDecimalComma(languageCode), languageCode), TranscriptHistoryStore.sharedFileName(SharedKind.Conversation, record.title, record.startedAt, localOffset(record.startedAt)))

private fun subtitlesShareSheet(context: Context, record: TranscriptSessionRecord, languageCode: String): Intent {
    val title = record.title ?: tr("שיחה מתוך אוזן", "Conversation from Ozen")
    val file = SharedFile.create(context.cacheDir, TranscriptHistoryStore.sharedFileName(SharedKind.Conversation, record.title, record.startedAt, localOffset(record.startedAt)).removeSuffix(".txt") + ".srt")
    file.writeText(HistorySubtitles.srt(record, languageCode))
    val uri = FileProvider.getUriForFile(context, context.packageName + ".share", file)
    val send = Intent(Intent.ACTION_SEND).setType(SubtitleFormat.Srt.mime).putExtra(Intent.EXTRA_SUBJECT, title)
        .putExtra(Intent.EXTRA_STREAM, uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    send.clipData = ClipData.newRawUri(null, uri)
    return Intent.createChooser(send, null)
}

/** Writes every saved conversation, oldest first, loading each one only when its turn comes. False when none could be written. */
internal fun writeAllConversations(conversations: SavedConversations, marksUncertain: Boolean, languageCode: String, out: Appendable): Boolean =
    writeAllConversationsCounting(conversations, marksUncertain, languageCode, out).wroteAny

/** As [writeAllConversations], and says how many conversations could not be read and were left out of the text. */
internal fun writeAllConversationsCounting(
    conversations: SavedConversations,
    marksUncertain: Boolean,
    languageCode: String,
    out: Appendable,
    summaries: List<TranscriptSessionSummary?> = conversations.listForExport(),
): ExportAllOutcome {
    val records = summaries.sortedBy { it?.startedAt }.asSequence().map { summary ->
        try {
            summary?.let { conversations.load(it.id) }
        } catch (_: IOException) {
            null
        }
    }
    return TranscriptHistoryStore.exportAllCounting(records, ::localOffset, marksUncertain, usesDecimalComma(languageCode), out, languageCode)
}

/**
 * Every saved conversation as one text file, sent through the share sheet:
 * the way to keep them all, as cloud backup is off. Null when none is saved.
 */
internal fun allConversationsShareSheet(context: Context, conversations: SavedConversations, marksUncertain: Boolean, languageCode: String, onSkipped: (Int) -> Unit = {}): Intent? {
    val summaries = conversations.listForExport()
    if (summaries.isEmpty()) return null
    val now = System.currentTimeMillis() / 1_000.0
    val file = SharedFile.create(context.cacheDir, TranscriptHistoryStore.exportAllFileName(now, localOffset(now)))
    val outcome = try {
        file.bufferedWriter(Charsets.UTF_8).use { writeAllConversationsCounting(conversations, marksUncertain, languageCode, it, summaries) }
    } catch (error: IOException) {
        file.delete()
        throw error
    }
    onSkipped(outcome.skipped)
    if (!outcome.wroteAny) {
        file.delete()
        return null
    }
    val uri = FileProvider.getUriForFile(context, context.packageName + ".share", file)
    val send = Intent(Intent.ACTION_SEND).setType("text/plain")
        .putExtra(Intent.EXTRA_SUBJECT, tr("כל השיחות מתוך אוזן", "All conversations from Ozen"))
        .putExtra(Intent.EXTRA_STREAM, uri)
        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    send.clipData = ClipData.newRawUri(null, uri)
    return Intent.createChooser(send, null)
}

/** The share sheet for a conversation or the starred lines: as a message, or past [LONGEST_SHARED_TEXT] as a file. */
internal fun textShareSheet(context: Context, subject: String, text: String, fileName: String = SharedFileName.make(subject) + ".txt"): Intent {
    val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_SUBJECT, subject)
    if (text.length <= LONGEST_SHARED_TEXT) {
        send.putExtra(Intent.EXTRA_TEXT, text)
    } else {
        val file = SharedFile.create(context.cacheDir, fileName)
        file.writeText(text)
        val uri = FileProvider.getUriForFile(context, context.packageName + ".share", file)
        send.putExtra(Intent.EXTRA_STREAM, uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        send.clipData = ClipData.newRawUri(null, uri)
    }
    return Intent.createChooser(send, null)
}

internal fun localOffset(at: Double): Int =
    ZoneId.systemDefault().rules.getOffset(Instant.ofEpochMilli((at * 1_000).toLong())).totalSeconds
