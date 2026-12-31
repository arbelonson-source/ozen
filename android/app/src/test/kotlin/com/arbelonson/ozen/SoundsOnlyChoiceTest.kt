package com.arbelonson.ozen

import android.content.SharedPreferences
import java.io.File
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

internal class DiskPreferences(val disk: MutableMap<String, Any?> = mutableMapOf()) : SharedPreferences {
    var commitFails = false

    override fun getAll(): MutableMap<String, *> = disk.toMutableMap()
    override fun getString(key: String?, defValue: String?): String? = disk[key] as? String ?: defValue
    override fun getStringSet(key: String?, defValues: MutableSet<String>?): MutableSet<String>? = defValues
    override fun getInt(key: String?, defValue: Int): Int = disk[key] as? Int ?: defValue
    override fun getLong(key: String?, defValue: Long): Long = disk[key] as? Long ?: defValue
    override fun getFloat(key: String?, defValue: Float): Float = disk[key] as? Float ?: defValue
    override fun getBoolean(key: String?, defValue: Boolean): Boolean = disk[key] as? Boolean ?: defValue
    override fun contains(key: String?): Boolean = key in disk
    override fun registerOnSharedPreferenceChangeListener(listener: SharedPreferences.OnSharedPreferenceChangeListener?) = Unit
    override fun unregisterOnSharedPreferenceChangeListener(listener: SharedPreferences.OnSharedPreferenceChangeListener?) = Unit

    override fun edit(): SharedPreferences.Editor = object : SharedPreferences.Editor {
        private val changes = mutableMapOf<String, Any?>()

        private fun put(key: String?, value: Any?): SharedPreferences.Editor {
            changes[key!!] = value
            return this
        }

        override fun putString(key: String?, value: String?): SharedPreferences.Editor = put(key, value)
        override fun putStringSet(key: String?, values: MutableSet<String>?): SharedPreferences.Editor = put(key, values)
        override fun putInt(key: String?, value: Int): SharedPreferences.Editor = put(key, value)
        override fun putLong(key: String?, value: Long): SharedPreferences.Editor = put(key, value)
        override fun putFloat(key: String?, value: Float): SharedPreferences.Editor = put(key, value)
        override fun putBoolean(key: String?, value: Boolean): SharedPreferences.Editor = put(key, value)
        override fun remove(key: String?): SharedPreferences.Editor = put(key, null)
        override fun clear(): SharedPreferences.Editor {
            disk.keys.forEach { changes[it] = null }
            return this
        }

        override fun commit(): Boolean {
            if (commitFails) return false
            disk.putAll(changes)
            return true
        }

        override fun apply() = Unit
    }
}

class SoundsOnlyChoiceTest {
    @Test
    fun `the choice is on disk as soon as it is made, so a process killed right after restarts into sounds alone`() {
        val preferences = DiskPreferences()
        PreferencesSoundsOnlyStore(preferences).chosen = true

        val afterKill = PreferencesSoundsOnlyStore(DiskPreferences(preferences.disk))
        assertTrue(afterKill.chosen)

        afterKill.chosen = false
        assertFalse(PreferencesSoundsOnlyStore(DiskPreferences(preferences.disk)).chosen)
    }

    @Test
    fun `sounds alone asks for the same permissions as captions, notifications included from Android 13`() {
        assertEquals(listOf("android.permission.RECORD_AUDIO"), ListeningPermissions.wanted(32))
        assertEquals(listOf("android.permission.RECORD_AUDIO", "android.permission.POST_NOTIFICATIONS"), ListeningPermissions.wanted(33))
    }

    private fun toSave(chosen: Boolean = false, handedOver: Boolean = false, stoppedByItself: Boolean = false, waitingForCall: Boolean = false) =
        SoundsOnlyChoice.toSave(chosen, handedOver, stoppedByItself, waitingForCall)

    @Test
    fun `sounds alone that listen are the saved choice, except those kept only while a recording is transcribed`() {
        assertEquals(true, toSave(chosen = true))
        assertEquals(false, toSave(chosen = true, handedOver = true))
    }

    @Test
    fun `sounds alone the person ended, or that never opened at their tap, are no longer the saved choice`() {
        assertEquals(false, toSave())
        assertEquals(false, toSave(handedOver = true))
    }

    @Test
    fun `sounds alone that stopped by themselves because the microphone would not open leave the saved choice as it was`() {
        assertNull(toSave(stoppedByItself = true))
    }

    @Test
    fun `sounds alone waiting for a call to end leave the saved choice as it was`() {
        assertNull(toSave(waitingForCall = true))
    }

    @Test
    fun `sounds kept only for a recording that stopped by themselves are still not the saved choice`() {
        assertEquals(false, toSave(handedOver = true, stoppedByItself = true))
    }

    @Test
    fun `every row saves what the table says, or leaves the saved choice as it was`() {
        val file = File(System.getProperty("ozen.fixtures"), "logic/sounds-only-choice-to-save.json")
        val rows = Json.parseToJsonElement(file.readText(Charsets.UTF_8)).jsonObject.getValue("rows").jsonArray.map { it.jsonObject }
        assertTrue(rows.size >= 7)
        val wrong = rows.mapNotNull { row ->
            fun flag(key: String) = row.getValue(key).jsonPrimitive.boolean
            val saved = SoundsOnlyChoice.toSave(flag("chosen"), flag("handedOver"), flag("stoppedByItself"), flag("waitingForCall"))
            val expected = row.getValue("expected").takeUnless { it is JsonNull }?.jsonPrimitive?.boolean
            "${row.getValue("name").jsonPrimitive.content}: $saved, expected $expected".takeIf { saved != expected }
        }
        assertEquals(emptyList(), wrong)
    }
}
