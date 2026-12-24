package com.arbelonson.ozen

import com.arbelonson.ozen.core.AppSettings

internal fun AppSettings.forgetMeasuredSpeed() {
    phoneSpeed = null
    phoneLiveMeasurement = null
}

internal fun AppSettings.takeMeasuredSpeedFrom(before: AppSettings) {
    phoneSpeed = before.phoneSpeed
    phoneLiveMeasurement = before.phoneLiveMeasurement
}
