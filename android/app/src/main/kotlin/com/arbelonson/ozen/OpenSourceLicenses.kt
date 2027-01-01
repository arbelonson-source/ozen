package com.arbelonson.ozen

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Description
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.Chevron
import com.arbelonson.ozen.ui.SettingRow
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

@Composable
internal fun LicenseRow() {
    var open by rememberSaveable { mutableStateOf(false) }
    val title = tr("רישיונות קוד פתוח", "Open source licenses")
    SettingRow(title, icon = Icons.Rounded.Description, onClick = { open = true }, trailing = { Chevron() })
    if (open) {
        Dialog(onDismissRequest = { open = false }, properties = DialogProperties(usePlatformDefaultWidth = false)) {
            Surface(Modifier.fillMaxSize()) {
                Column(Modifier.safeDrawingPadding()) {
                    Row(Modifier.padding(start = 20.dp, end = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                        Text(title, Modifier.weight(1f).semantics { heading() }, style = MaterialTheme.typography.titleLarge)
                        TextButton(onClick = { open = false }) { Text(tr("סגירה", "Close")) }
                    }
                    HorizontalDivider()
                    LicenseText()
                }
            }
        }
    }
}

@Composable
private fun LicenseText() {
    val assets = LocalContext.current.assets
    var attempt by remember { mutableIntStateOf(0) }
    val paragraphs by produceState<List<String>?>(null, assets, attempt) {
        value = withContext(Dispatchers.IO) {
            try {
                assets.open("THIRD-PARTY-NOTICES.txt").bufferedReader().use { reader ->
                    buildList<String> {
                        val block = StringBuilder()
                        reader.forEachLine { line ->
                            if (line.isBlank() || block.length > 900) {
                                if (block.isNotEmpty()) add(block.toString().trim())
                                block.clear()
                            }
                            if (line.isNotBlank()) block.appendLine(line)
                        }
                        if (block.isNotEmpty()) add(block.toString().trim())
                    }
                }
            } catch (_: java.io.IOException) {
                emptyList()
            }
        }
    }
    val content = paragraphs
    if (content == null) {
        LinearProgressIndicator(Modifier.fillMaxWidth())
    } else if (content.isEmpty()) {
        TextButton(onClick = { attempt++ }) { Text(tr("נסו שוב", "Try again")) }
    } else {
        LazyColumn(contentPadding = PaddingValues(20.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            items(content) { Text(it, style = MaterialTheme.typography.bodyMedium) }
        }
    }
}
