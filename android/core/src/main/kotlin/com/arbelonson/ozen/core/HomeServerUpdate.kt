package com.arbelonson.ozen.core

object HomeServerRelease {
    const val OLDEST_CURRENT = "v0.4.129"

    fun isOutOfDate(release: String?): Boolean {
        val said = release?.trim().orEmpty()
        if (said.isEmpty()) return true
        val found = numbers(said) ?: return false
        val needed = numbers(OLDEST_CURRENT) ?: return false
        val difference = found.zip(needed).firstOrNull { (a, b) -> a != b } ?: return false
        return difference.first < difference.second
    }

    private fun numbers(release: String): List<Long>? {
        val parts = release.removePrefix("v").substringBefore('-').split('.')
        val numbers = parts.mapNotNull { it.toLongOrNull() }
        return numbers.takeIf { parts.size == 3 && numbers.size == 3 }
    }
}

data class HomeServerUpdateNotice(
    private val outOfDate: Set<String> = emptySet(),
    private val dismissed: Set<String> = emptySet(),
) {
    fun heard(address: String, release: String?): HomeServerUpdateNotice =
        if (HomeServerRelease.isOutOfDate(release)) {
            copy(outOfDate = outOfDate + address)
        } else {
            HomeServerUpdateNotice(outOfDate - address, dismissed - address)
        }

    fun isOutOfDate(address: String): Boolean = address in outOfDate

    fun showsBanner(engine: TranscriptionEngineKind?, address: String): Boolean =
        engine == TranscriptionEngineKind.HomeServer && isOutOfDate(address) && address !in dismissed

    fun dismiss(address: String): HomeServerUpdateNotice = copy(dismissed = dismissed + address)

    companion object {
        const val HELP_URL = "https://github.com/arbelonson-source/ozen/blob/master/docs/home-computer.md#keeping-it-updated"

        fun title(): String = tr("התוכנה של אוזן במחשב בבית לא מעודכנת. צריך להוריד שוב את קובץ ההתקנה ולהריץ אותו.", "Your home computer’s Ozen is out of date. Download the setup again and run it.")

        fun detail(): String = tr("אם מישהו עזר בהתקנה, כדאי לבקש עזרה שוב. ב־Linux מורידים קודם את הקבצים החדשים.", "If someone else set it up, ask them. On Linux, get the newer files first.")

        fun helpButton(): String = tr("איך מעדכנים את המחשב", "How to update the computer")

        fun spoken(): String = title() + " " + detail()
    }
}
