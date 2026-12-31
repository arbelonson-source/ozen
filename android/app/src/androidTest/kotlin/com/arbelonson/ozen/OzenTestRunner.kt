package com.arbelonson.ozen

import android.Manifest
import android.app.Application
import android.os.Build
import android.os.Bundle
import androidx.test.runner.AndroidJUnitRunner
import com.arbelonson.ozen.core.ReleaseFileFetching
import java.io.File
import java.io.IOException
import java.net.URI

class OzenTestRunner : AndroidJUnitRunner() {
    private var watchStartup = false

    private var timeStartup = false

    private var withoutMicrophone = false

    override fun onCreate(arguments: Bundle?) {
        timeStartup = arguments?.getString("class").orEmpty() == "com.arbelonson.ozen.StartupWaitDeviceTest"
        withoutMicrophone = arguments?.getString("class").orEmpty().substringBefore('#') == "com.arbelonson.ozen.CallWithoutMicrophoneDeviceTest"
        watchStartup = arguments?.getString("class").orEmpty().split(',').all { it.substringBefore('#').endsWith("StrictModeSessionDeviceTest") }
        super.onCreate(arguments)
    }

    override fun callApplicationOnCreate(app: Application) {
        if (watchStartup) StrictModeWatch.install()
        CaptionSession.newModelFetcher = { NoDownloads }
        if (timeStartup) StartupWait.prepare(app as OzenApplication)
        super.callApplicationOnCreate(app)
        for (permission in ListeningPermissions.wanted(Build.VERSION.SDK_INT)) if (!withoutMicrophone || permission != Manifest.permission.RECORD_AUDIO) uiAutomation.grantRuntimePermission(app.packageName, permission)
        // After the permissions: captions started without the microphone never reach the home computer.
        if (timeStartup) StartupWait.launch(app as OzenApplication)
        (app as OzenApplication).settings.change { it.hasCompletedOnboarding = true }
        app.captions.launchHandled = !timeStartup
        app.captions.modelFetcher = NoDownloads
    }
}

private object NoDownloads : ReleaseFileFetching {
    override fun fetch(url: URI, from: Long, appendingTo: File, received: (Long) -> Unit) = throw IOException("device tests never download a model")

    override fun sha256(file: File): String = ""
}
