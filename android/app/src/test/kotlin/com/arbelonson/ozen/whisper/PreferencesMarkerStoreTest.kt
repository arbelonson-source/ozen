package com.arbelonson.ozen.whisper

import android.content.SharedPreferences
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotSame
import kotlin.test.assertTrue

private class SlowDisk : SharedPreferences {
    @Volatile
    var stored: String? = "loading model"
    val queuedOnly = CopyOnWriteArrayList<String>()
    val committers = CopyOnWriteArrayList<Thread>()
    val removing = CountDownLatch(1)
    val release = CountDownLatch(1)

    override fun getString(key: String?, defValue: String?): String? = stored ?: defValue

    override fun edit(): SharedPreferences.Editor = object : SharedPreferences.Editor {
        private var value: String? = null
        private var removes = false

        override fun putString(key: String?, value: String?) = apply { this.value = value }

        override fun remove(key: String?) = apply { removes = true }

        override fun commit(): Boolean {
            committers += Thread.currentThread()
            if (removes) {
                removing.countDown()
                release.await(10, TimeUnit.SECONDS)
            }
            stored = value
            return true
        }

        override fun apply() {
            queuedOnly += "apply"
        }

        override fun putStringSet(key: String?, values: MutableSet<String>?) = this

        override fun putInt(key: String?, value: Int) = this

        override fun putLong(key: String?, value: Long) = this

        override fun putFloat(key: String?, value: Float) = this

        override fun putBoolean(key: String?, value: Boolean) = this

        override fun clear() = this
    }

    override fun getAll(): MutableMap<String, *> = mutableMapOf<String, Any?>()

    override fun getStringSet(key: String?, defValues: MutableSet<String>?) = defValues

    override fun getInt(key: String?, defValue: Int) = defValue

    override fun getLong(key: String?, defValue: Long) = defValue

    override fun getFloat(key: String?, defValue: Float) = defValue

    override fun getBoolean(key: String?, defValue: Boolean) = defValue

    override fun contains(key: String?) = stored != null

    override fun registerOnSharedPreferenceChangeListener(listener: SharedPreferences.OnSharedPreferenceChangeListener?) {}

    override fun unregisterOnSharedPreferenceChangeListener(listener: SharedPreferences.OnSharedPreferenceChangeListener?) {}
}

class PreferencesMarkerStoreTest {
    @Test
    fun `clearing is written through to disk, and not on the thread that asked`() {
        val disk = SlowDisk()
        PreferencesMarkerStore(disk).clear()
        assertTrue(disk.removing.await(10, TimeUnit.SECONDS), "never committed; only queued: ${disk.queuedOnly}")
        assertNotSame(Thread.currentThread(), disk.committers.single())
        disk.release.countDown()
        assertEquals(null, PreferencesMarkerStore(disk).read())
    }

    @Test
    fun `a clear still being written cannot overtake the next load's marker`() {
        val disk = SlowDisk()
        val store = PreferencesMarkerStore(disk)
        store.clear()
        assertTrue(disk.removing.await(10, TimeUnit.SECONDS))
        val beginning = thread { store.write("loading the next model") }
        beginning.join(300)
        disk.release.countDown()
        beginning.join(10_000)
        assertEquals("loading the next model", store.read())
    }
}
