package com.arbelonson.ozen

import android.os.Debug

fun javaHeapInUse(): Long {
    val runtime = Runtime.getRuntime()
    repeat(3) {
        runtime.gc()
        System.runFinalization()
    }
    return runtime.totalMemory() - runtime.freeMemory()
}

fun nativeHeapInUse(): Long {
    javaHeapInUse()
    return Debug.getNativeHeapAllocatedSize()
}
