package com.arbelonson.ozen.core

class AwaySounds(record: String?, now: Double) {
    private var waiting: List<SoundAlert> = kept(AwaySoundRecord.decodeAll(record, now))

    val record: String? get() = waiting.takeIf { it.isNotEmpty() }?.let { AwaySoundRecord.encode(it) }

    fun heard(alert: SoundAlert) {
        val key = SoundEventCatalog.alertKey(alert.event)
        waiting = kept(waiting.filter { SoundEventCatalog.alertKey(it.event) != key } + alert)
    }

    fun returned(bannerStillUp: (SoundAlert) -> Boolean): List<SoundAlert> {
        val missed = waiting.filterNot(bannerStillUp).map(AwaySoundRecord::inCurrentLanguage)
        waiting = emptyList()
        return missed
    }

    companion object {
        const val KEPT_AT_MOST = 3

        private fun kept(heard: List<SoundAlert>): List<SoundAlert> =
            heard.sortedWith(compareByDescending<SoundAlert> { it.event.importance }.thenByDescending { it.timestamp }).take(KEPT_AT_MOST)
    }
}
