package com.arbelonson.ozen

import android.os.Bundle
import android.os.Debug
import android.os.ParcelFileDescriptor
import android.os.Process
import android.os.SystemClock
import android.util.Log
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.TranscriptHistoryStore
import java.io.File
import java.util.Random
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class LongSessionDeviceTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private val app = context.applicationContext as OzenApplication

    private data class Sample(
        val minute: Double,
        val javaKb: Long,
        val nativeKb: Long,
        val pssKb: Long,
        val threads: Int,
        val files: Int,
        val cpuSeconds: Double,
        val lines: Int,
        val drawnLines: Int,
        val savedLines: Int,
        val savedBytes: Long,
        val journalBytes: Long,
    ) {
        fun row() = "%.1f,%d,%d,%d,%d,%d,%.1f,%d,%d,%d,%d,%d".format(
            minute, javaKb, nativeKb, pssKb, threads, files, cpuSeconds, lines, drawnLines, savedLines, savedBytes, journalBytes,
        )
    }

    @Test
    fun captionsLeftRunningKeepMemoryThreadsAndOpenFilesFlat(): Unit = runBlocking {
        val arguments = InstrumentationRegistry.getArguments()
        val minutes = arguments.getString("longSessionMinutes")?.toInt()
        val clips = clips()
        val wanted = if (arguments.getString("longSessionModel") == "hebrew") CaptionSession.MODEL_FILE else BASE
        assumeTrue("put clips in wer-clips or device-test/clip.wav, and $wanted in ${context.filesDir.path}", clips.isNotEmpty() && File(context.filesDir, wanted).exists())

        val cycle = cycle(if (minutes == null) clips.take(SHORT_CLIPS) else clips, if (minutes == null) 10 else 30)
        val audio = ClipAudio(cycle, loop = true)
        val work = File(context.cacheDir, "long-session").apply { deleteRecursively(); mkdirs() }
        val history = File(work, "history")
        val journal = File(work, "journal.log")
        val before = app.settings.current.value.copy()
        app.settings.change { it.phoneModelFile = wanted.takeIf { file -> file == BASE } }
        val session = withContext(Dispatchers.Main) {
            CaptionState.clear()
            CaptionSession(context, app.settings, app.homeServerCode, app.cloudKeys, audio, historyFolder = history, journalFile = journal)
        }
        val restore = putInApp(session)
        shell("svc power stayon true")
        shell("input keyevent KEYCODE_WAKEUP")
        shell("wm dismiss-keyguard")
        val samples = mutableListOf<Sample>()
        try {
            ActivityScenario.launch(MainActivity::class.java).use { screen ->
                screen.onActivity { ListeningService.start(it) }
                val listening = withTimeoutOrNull(600_000) {
                    while (withContext(Dispatchers.Main) { session.pipeline.phase } != PipelinePhase.Listening) delay(500)
                    true
                }
                assertNotNull("captions never started: ${CaptionState.screen.value.phase}", listening)
                val started = SystemClock.elapsedRealtime()
                say("model $wanted, one cycle of audio ${cycle.size / 16_000} s")
                say("minute,javaKb,nativeKb,pssKb,threads,openFiles,cpuSeconds,lines,drawnLines,savedLines,savedBytes,journalBytes")
                suspend fun take() {
                    val sample = sample(session, history, journal, (SystemClock.elapsedRealtime() - started) / 60_000.0)
                    samples += sample
                    say(sample.row())
                    say("threads: " + threadNames())
                }
                take()
                val count = if (minutes == null) SHORT_CYCLES else minutes / SAMPLE_MINUTES
                for (turn in 1..count) {
                    if (minutes == null) {
                        val due = turn * cycle.size.toLong()
                        val fed = withTimeoutOrNull(cycle.size / 16L * 3) {
                            while (audio.fedSamples < due) delay(500)
                            true
                        }
                        assertNotNull("the audio stopped being taken at ${audio.fedSamples} of $due samples, ${session.pipeline.phase}", fed)
                    } else {
                        delay(maxOf(0L, started + turn * SAMPLE_MINUTES * 60_000L - SystemClock.elapsedRealtime()))
                    }
                    take()
                    if (samples.size > 2) {
                        val grown = growth(samples[1], samples.last())
                        assertTrue(grown.joinToString("; "), grown.isEmpty())
                    }
                    val phase = withContext(Dispatchers.Main) { session.pipeline.phase }
                    assertTrue("captions stopped by themselves: $phase", phase == PipelinePhase.Listening)
                }
            }
        } finally {
            withContext(Dispatchers.Main) { session.stopFromNotification() }
            delay(1_000)
            ListeningService.running = false
            withContext(Dispatchers.Main) {
                session.close()
                CaptionState.clear()
            }
            restore()
            // Captions this long measure the machine's speed, and on a slow one every later test would find the big models "too slow".
            app.settings.change {
                it.phoneModelFile = before.phoneModelFile
                it.takeMeasuredSpeedFrom(before)
            }
            shell("svc power stayon false")
            work.deleteRecursively()
        }
        check(samples)
    }

    private fun growth(base: Sample, now: Sample): List<String> {
        val added = now.lines - base.lines
        val at = "at minute %.1f".format(now.minute)
        return listOfNotNull(
            "$at ${now.threads} threads, ${base.threads} before".takeIf { now.threads > base.threads + 12 },
            "$at ${now.files} open files, ${base.files} before".takeIf { now.files > base.files + 20 },
            "$at Java heap ${now.javaKb} KB, ${base.javaKb} before, $added lines added".takeIf { now.javaKb > base.javaKb + 8_192 + added * 4 },
            "$at native heap ${now.nativeKb} KB, ${base.nativeKb} before".takeIf { now.nativeKb > base.nativeKb + 98_304 },
            "$at total PSS ${now.pssKb} KB, ${base.pssKb} before".takeIf { now.pssKb > base.pssKb + 196_608 },
        )
    }

    private fun check(samples: List<Sample>) {
        val base = samples[1]
        val last = samples.last()
        val wrong = listOfNotNull(
            "no new lines after ${base.lines}, so nothing was exercised".takeIf { last.lines <= base.lines },
            "${last.drawnLines} lines drawn".takeIf { last.drawnLines > 200 },
            "${last.savedLines} of ${last.lines} lines saved".takeIf { last.savedLines < last.lines - 3 },
            "${last.savedBytes} bytes saved for ${last.savedLines} lines".takeIf { last.savedBytes > 8_192 + last.savedLines * 2_048L },
        )
        assertTrue(wrong.joinToString("; "), wrong.isEmpty())
    }

    private suspend fun sample(session: CaptionSession, history: File, journal: File, minute: Double): Sample {
        val (lines, drawn) = withContext(Dispatchers.Main) { session.pipeline.segments.size to CaptionState.screen.value.lines.size }
        val cpu = Process.getElapsedCpuTime() / 1_000.0
        val java = javaHeapInUse() / 1_024
        val memory = Debug.MemoryInfo().also(Debug::getMemoryInfo)
        val saved = TranscriptHistoryStore(history).let { store -> store.listSummaries().sumOf { store.load(it.id)?.segments?.size ?: 0 } }
        return Sample(
            minute = minute,
            javaKb = java,
            nativeKb = Debug.getNativeHeapAllocatedSize() / 1_024,
            pssKb = memory.totalPss.toLong(),
            threads = File("/proc/self/task").list()?.size ?: -1,
            files = File("/proc/self/fd").list()?.size ?: -1,
            cpuSeconds = cpu,
            lines = lines,
            drawnLines = drawn,
            savedLines = saved,
            savedBytes = history.walk().filter { it.isFile }.sumOf { it.length() },
            journalBytes = journal.length(),
        )
    }

    private fun threadNames(): String = File("/proc/self/task").listFiles().orEmpty()
        .mapNotNull { runCatching { File(it, "comm").readText().trim().replace(Regex("[0-9]+"), "#") }.getOrNull() }
        .groupingBy { it }.eachCount().entries.sortedByDescending { it.value }.joinToString(" ") { "${it.key}=${it.value}" }

    private fun say(line: String) {
        Log.i("OzenLongSession", line)
        instrumentation.sendStatus(2, Bundle().apply { putString("longsession", line) })
    }

    private fun clips(): List<FloatArray> {
        val folder = File(context.filesDir, "wer-clips")
        val read = folder.listFiles { file -> file.name.startsWith("he") && file.name.endsWith(".wav") }.orEmpty().sortedBy { it.name }
        val reading = File(File(context.filesDir, "device-test"), "clip.wav")
        return (read.ifEmpty { listOf(reading).filter { it.exists() } }).map(DeviceClips::readWav)
    }

    private fun cycle(clips: List<FloatArray>, quietSeconds: Int): FloatArray {
        val room = Random(ClipAudio.ROOM_SEED)
        fun quiet(seconds: Int) = List(seconds * 10) { ClipAudio.roomNoise(room) }
        val parts = clips.flatMap { listOf(it) + quiet(2) } + quiet(quietSeconds)
        val joined = FloatArray(parts.sumOf { it.size })
        var at = 0
        for (part in parts) {
            part.copyInto(joined, at)
            at += part.size
        }
        return joined
    }

    private fun putInApp(session: CaptionSession): () -> Unit {
        val type = OzenApplication::class.java
        val original = type.getDeclaredField("session").apply { isAccessible = true }.get(app)
        val holders = type.declaredFields.onEach { it.isAccessible = true }.filter { it.get(app) === original }
        val replacement = lazyOf(session).also { it.value }
        holders.forEach { it.set(app, replacement) }
        check(app.captions === session)
        return { holders.forEach { it.set(app, original) } }
    }

    private fun shell(command: String) {
        ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand(command)).use { it.readBytes() }
    }

    private companion object {
        const val BASE = "ggml-base-q5_1.bin"
        const val SHORT_CLIPS = 6
        const val SHORT_CYCLES = 4
        const val SAMPLE_MINUTES = 10
    }
}
