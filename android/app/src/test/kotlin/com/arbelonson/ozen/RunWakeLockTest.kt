package com.arbelonson.ozen

import kotlin.test.Test
import kotlin.test.assertEquals

class RunWakeLockTest {
    private val log = mutableListOf<String>()
    private val lock = object : TimedLock {
        override fun acquire(timeoutMillis: Long) {
            log += "acquire $timeoutMillis"
        }

        override fun release() {
            log += "release"
        }
    }

    @Test
    fun theLockIsTakenOnceWithATimeLimit() {
        val wake = RunWakeLock(lock)
        wake.hold()
        wake.hold()
        assertEquals(listOf("acquire ${RunWakeLock.LIMIT_MILLISECONDS}"), log)
        assertEquals(4 * 60 * 60 * 1_000L, RunWakeLock.LIMIT_MILLISECONDS)
    }

    @Test
    fun theLockIsLetGoOnceAndNeverWhenNotHeld() {
        val wake = RunWakeLock(lock)
        wake.release()
        wake.hold()
        wake.release()
        wake.release()
        assertEquals(listOf("acquire ${RunWakeLock.LIMIT_MILLISECONDS}", "release"), log)
    }

    @Test
    fun aLockLetGoCanBeTakenAgain() {
        val wake = RunWakeLock(lock)
        wake.hold()
        wake.release()
        wake.hold()
        assertEquals(3, log.size)
    }
}
