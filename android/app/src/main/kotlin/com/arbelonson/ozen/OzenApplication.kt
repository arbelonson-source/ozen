package com.arbelonson.ozen

import android.app.ActivityManager
import android.app.Application
import android.os.Debug
import android.os.Handler
import android.text.format.DateFormat
import com.arbelonson.ozen.core.ClockFormat
import com.arbelonson.ozen.core.CloudHTTP
import com.arbelonson.ozen.core.PhoneModelPartialCleanup
import com.arbelonson.ozen.core.SettingsStore
import com.arbelonson.ozen.core.TranslationTable
import com.arbelonson.ozen.core.UrlConnectionCloudHTTP
import com.arbelonson.ozen.core.errorGuardedScope
import java.io.File

class OzenApplication : Application() {
    val settings by lazy { SettingsHolder(SettingsStore(File(filesDir, "ozen-settings.json"))) }
    val homeServerCode by lazy { HomeServerCodeStore(File(noBackupFilesDir, "home-server-code"), KeystoreCodeCipher()) }
    val cloudKeys by lazy { CloudKeyStore(File(noBackupFilesDir, "cloud-keys"), KeystoreCodeCipher("ozen-cloud-keys")) }
    val pairing by lazy { PairingRequests(settings, homeServerCode::save).also { it.onPaired = { engineSettings.pairedWithAComputer() } } }
    @Volatile
    var cloudKeyCheckHTTP: CloudHTTP = UrlConnectionCloudHTTP()
    val engineSettings by lazy {
        EngineSettings(settings, cloudKeys, homeServerCode, { captions.checkHomeComputer() }, errorGuardedScope { captions.noteUnrelatedError(it) }, http = { cloudKeyCheckHTTP.send(it) }, totalMemory = ::totalMemory) { captions.settingsChanged() }
    }
    private val session = lazy { CaptionSession(this, settings, homeServerCode, cloudKeys) }
    val captions by session
    val transcriber by lazy { FileTranscriber(this, settings, captions) }

    private fun totalMemory(): Long? = ActivityManager.MemoryInfo().also { getSystemService(ActivityManager::class.java)?.getMemoryInfo(it) }.totalMem.takeIf { it > 0 }

    override fun onCreate() {
        super.onCreate()
        ClockFormat.phoneUses24Hours = { DateFormat.is24HourFormat(this) }
        Thread({ PhoneModelPartialCleanup.removeStale(filesDir, System.currentTimeMillis()) }, "ozen-part-cleanup").start()
        Thread({ runCatching { TranslationTable.table(StartCaptionsRequest.appLanguage(settings)) } }, "ozen-translations").start()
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
