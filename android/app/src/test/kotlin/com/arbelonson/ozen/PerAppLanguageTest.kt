package com.arbelonson.ozen

import com.arbelonson.ozen.core.AppLanguage
import com.arbelonson.ozen.core.UILanguage
import kotlin.test.Test
import kotlin.test.assertEquals

class PerAppLanguageTest {
    @Test
    fun `a language picked in the phone's per-app settings replaces a different one picked in the app`() {
        assertEquals(AppLanguage.French, PerAppLanguage.reconciled(AppLanguage.English, listOf("fr-FR")))
        assertEquals(AppLanguage.ChineseSimplified, PerAppLanguage.reconciled(AppLanguage.Hebrew, listOf("zh-Hans")))
        assertEquals(AppLanguage.Hebrew, PerAppLanguage.reconciled(AppLanguage.English, listOf("iw")))
        assertEquals(AppLanguage.Hebrew, PerAppLanguage.reconciled(AppLanguage.English, listOf("he")))
    }

    @Test
    fun `the same language, no phone choice, or the System choice stays as it is`() {
        assertEquals(AppLanguage.English, PerAppLanguage.reconciled(AppLanguage.English, listOf("en-GB")))
        assertEquals(AppLanguage.English, PerAppLanguage.reconciled(AppLanguage.English, emptyList()))
        assertEquals(AppLanguage.System, PerAppLanguage.reconciled(AppLanguage.System, listOf("fr")))
        assertEquals(AppLanguage.English, PerAppLanguage.reconciled(AppLanguage.English, listOf("ja")))
    }

    @Test
    fun `the tag the app gives the phone is the one the phone list uses, and empty for System`() {
        assertEquals("zh-Hans", PerAppLanguage.tagFor(AppLanguage.ChineseSimplified))
        assertEquals("he", PerAppLanguage.tagFor(AppLanguage.Hebrew))
        assertEquals("", PerAppLanguage.tagFor(AppLanguage.System))
        for (language in UILanguage.entries) assertEquals(language, UILanguage.match(PerAppLanguage.tagFor(AppLanguage.following(language))))
    }

    @Test
    fun `the phone restarts the screen itself only when the list it holds changes, so the app restarts it otherwise`() {
        assertEquals(true, PerAppLanguage.changesPhoneList(emptyList(), AppLanguage.French))
        assertEquals(true, PerAppLanguage.changesPhoneList(listOf("en"), AppLanguage.French))
        assertEquals(true, PerAppLanguage.changesPhoneList(listOf("fr"), AppLanguage.System))
        assertEquals(false, PerAppLanguage.changesPhoneList(listOf("fr"), AppLanguage.French))
        assertEquals(false, PerAppLanguage.changesPhoneList(emptyList(), AppLanguage.System))
    }
}
