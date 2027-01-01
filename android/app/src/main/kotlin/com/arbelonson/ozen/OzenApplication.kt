package com.arbelonson.ozen

import android.app.Application
import android.os.Debug
import android.os.Handler
import android.text.format.DateFormat
import com.arbelonson.ozen.core.ClockFormat
import com.arbelonson.ozen.core.CloudHTTP
import com.arbelonson.ozen.core.PhoneModelPartialCleanup
import com.arbelonson.ozen.core.SettingsStore
import com.arbelonson.ozen.core.StartupResources
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.arbelonson.ozen.core.UrlConnectionCloudHTTP
import com.arbelonson.ozen.core.errorGuardedScope
import java.io.File

class OzenApplication : Application() {
    val settings by lazy { SettingsHolder(SettingsStore(File(filesDir, "ozen-settings.json"), File(noBackupFilesDir, "ozen-helper"))) }
    val homeServerCode by lazy { HomeServerCodeStore(File(noBackupFilesDir, "home-server-code"), KeystoreCodeCipher(), settings) }
    val cloudKeys by lazy { CloudKeyStore(File(noBackupFilesDir, "cloud-keys"), KeystoreCodeCipher("ozen-cloud-keys")) }
    val pairing by lazy { PairingRequests(homeServerCode).also { it.onPaired = { engineSettings.pairedWithAComputer() } } }
    @Volatile
    var cloudKeyCheckHTTP: CloudHTTP = UrlConnectionCloudHTTP()
    val engineSettings by lazy {
        EngineSettings(settings, cloudKeys, homeServerCode, { captions.checkHomeComputer() }, errorGuardedScope { captions.noteUnrelatedError(it) }, http = { cloudKeyCheckHTTP.send(it) }, followLanguage = { captions.phoneModels.followLanguage(it) }) { captions.settingsChanged() }
    }
    private var session = lazy { CaptionSession(this, settings, homeServerCode, cloudKeys) }
    val captions: CaptionSession get() = session.value
    private var recordings = lazy { FileTranscriber(this, settings, captions) }
    val transcriber: FileTranscriber get() = recordings.value

    /** The notes above the captions someone closed: read while the app starts, since its first screen asks for them on the main thread. */
    internal lateinit var closedNotes: PreferencesOpening
        private set

    override fun onCreate() {
        super.onCreate()
        closedNotes = openClosedNotes(this)
        ClockFormat.phoneUses24Hours = { DateFormat.is24HourFormat(this) }
        StartupResources.onMainThread = { mainLooper.isCurrentThread }
        Thread({
            val wait = PhoneModelChooser.readWait(PhoneModelChooser.waitFile(noBackupFilesDir))
            PhoneModelPartialCleanup.removeStale(filesDir, System.currentTimeMillis()) { !PhoneModelPartialCleanup.awaits(wait, it) }
        }, "ozen-part-cleanup").start()
        Thread({ runCatching { StartupResources.load(StartCaptionsRequest.appLanguage(settings)) } }, "ozen-translations").start()
        Thread({ runCatching { openChosenCode() } }, "ozen-code").start()
    }

    private fun openChosenCode() {
        homeServerCode.discardUnused()
        val chosen = settings.current.value
        when (chosen.engine) {
            TranscriptionEngineKind.HomeServer -> homeServerCode.read()
            TranscriptionEngineKind.Cloud -> cloudKeys.read(chosen.cloudProvider)
            else -> Unit
        }
    }

    internal fun replaceCaptions(replacement: CaptionSession) {
        session = lazyOf(replacement)
        recordings = lazy { FileTranscriber(this, settings, captions) }
    }

    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        if (!MemoryPressure.isWarning(level) || !session.isInitialized()) return
        val outOfSight = MemoryPressure.outOfSight(level)
        val severity = MemoryPressure.severity(level)
        val main = Handler(mainLooper)
        Thread({
            val footprint = Debug.getPss() * 1_024
            main.post { captions.memoryShort(footprintBytes = footprint, outOfSight = outOfSight, severity = severity) }
        }, "ozen-memory-reading").start()
    }
}
