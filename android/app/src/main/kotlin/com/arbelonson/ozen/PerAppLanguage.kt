package com.arbelonson.ozen

import android.app.LocaleManager
import android.content.Context
import android.os.Build
import android.os.LocaleList
import com.arbelonson.ozen.core.AppLanguage
import com.arbelonson.ozen.core.UILanguage

object PerAppLanguage {
    fun tagFor(language: AppLanguage): String = language.chosen?.localeTag ?: ""

    fun reconciled(chosen: AppLanguage, phoneAppTags: List<String>): AppLanguage {
        if (chosen == AppLanguage.System) return chosen
        val fromPhone = phoneAppTags.firstNotNullOfOrNull { UILanguage.match(it) } ?: return chosen
        return if (chosen.chosen == fromPhone) chosen else AppLanguage.following(fromPhone)
    }

    fun phoneTags(context: Context): List<String> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return emptyList()
        val list = context.getSystemService(LocaleManager::class.java)?.applicationLocales ?: return emptyList()
        return (0 until list.size()).map { list[it].toLanguageTag() }
    }

    fun publish(context: Context, language: AppLanguage) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        val manager = context.getSystemService(LocaleManager::class.java) ?: return
        val wanted = LocaleList.forLanguageTags(tagFor(language))
        if (manager.applicationLocales != wanted) manager.applicationLocales = wanted
    }
}
