package com.arbelonson.ozen

object ServiceRestart {
    fun shouldListen(systemRestart: Boolean, mayStartCaptions: Boolean, soundsOnly: Boolean = false, pausedByHand: Boolean = false): Boolean =
        !systemRestart || (!pausedByHand && (mayStartCaptions || soundsOnly))

    fun soundsOnlyAfterRestart(systemRestart: Boolean, chosenBeforeKill: Boolean): Boolean = systemRestart && chosenBeforeKill

    fun screenSaysCaptionsAreOff(appIsActive: Boolean, restartRefused: Boolean, microphoneGranted: Boolean): Boolean =
        appIsActive && !(restartRefused && microphoneGranted)

    fun refusalShownOnScreen(appIsActive: Boolean, restartRefused: Boolean, microphoneGranted: Boolean): Boolean =
        appIsActive && restartRefused && microphoneGranted
}
