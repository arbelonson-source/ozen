package com.arbelonson.ozen.core

import java.text.BreakIterator
import java.util.Locale

/**
 * Decides when an alert should also become a phone notification.
 *
 * On screen, a doorbell or her name buzzes and shows a banner. With the
 * phone in a pocket or the screen locked, captions keep running but none
 * of that is seen. So while the app is not in front, alerts turn into
 * notifications. They stay quiet while the app is in front (the banner
 * already shows), and the same sound or word notifies at most once per
 * cooldown, because a name said five times in a minute is one thing to
 * look at.
 */
class BackgroundAlertPolicy(
    var isEnabled: Boolean = true,
    var cooldownSeconds: Double = 30.0,
    /**
     * While this window is on, only a critical sound still notifies: her
     * name, an ordinary sound, wait until it ends.
     */
    var quietHours: QuietHours = QuietHours(),
) {
    private val lastNotified = HashMap<String, Double>()
    private val posted = LinkedHashSet<String>()

    /** The identifiers handed out since the last call, so they can be withdrawn once she is back. */
    fun takePostedIdentifiers(): List<String> {
        val taken = posted.toList()
        posted.clear()
        return taken
    }

    fun notification(alert: SoundAlert, appIsActive: Boolean, now: Double, utcOffsetSeconds: Int = 0): AlertNotificationContent? {
        val critical = alert.event.importance == SoundEvent.Importance.Critical
        if (!critical && quietHours.isQuiet(now, utcOffsetSeconds)) return null
        // By the same key as SoundEventPolicy's own cooldown, not the
        // identifier or the name: two classifier labels for one sound (a
        // ringtone and a phone ringing, a siren and a police siren) must
        // share it, or the classifier flipping labels notifies and buzzes
        // once per label. The names only match in Hebrew.
        val key = "sound-${SoundEventCatalog.alertKey(alert.event)}"
        // A siren that keeps sounding repeats on screen every
        // DEFAULT_COOLDOWN_SECONDS; the full cooldown swallowed every other
        // repeat, so a smoke alarm notified at 0 s and then at 40 s. One
        // second less keeps the repeat from falling a hair short, as on the
        // iPhone (5619b456).
        val cooldown = if (critical) minOf(cooldownSeconds, SoundEventPolicy.DEFAULT_COOLDOWN_SECONDS - 1) else cooldownSeconds
        if (!shouldNotify(key, appIsActive, now, cooldown)) return null
        return AlertNotificationContent(
            identifier = key,
            title = alert.event.name,
            body = if (critical) {
                tr("שימו לב! נשמע עכשיו ליד הטלפון.", "Attention! Heard just now near the phone.")
            } else {
                tr("נשמע עכשיו ליד הטלפון.", "Heard just now near the phone.")
            },
            threadIdentifier = "sounds",
            isUrgent = critical,
            importance = alert.event.importance,
        )
    }

    fun notification(hit: KeywordHit, lineText: String, appIsActive: Boolean, now: Double, utcOffsetSeconds: Int = 0): AlertNotificationContent? {
        if (quietHours.isQuiet(now, utcOffsetSeconds)) return null
        val key = "keyword-${hit.match.alertID.toString().uppercase()}"
        if (!shouldNotify(key, appIsActive, now, cooldownSeconds)) return null
        return AlertNotificationContent(
            identifier = key,
            title = tr("נאמר: %1", "Said: %1", listOf(AlertSuggestions.shown(hit.match.phrase, Localization.language))),
            // On the lock screen too, a line opening with an English word
            // would otherwise read out of order, and a phone number said in
            // it would read from its last group ("4567 123 050").
            body = rightToLeft(CaptionLayout.isolatingNumbers(excerpt(lineText, hit.match))),
            threadIdentifier = "keywords",
            isUrgent = false,
        )
    }

    private fun shouldNotify(key: String, appIsActive: Boolean, now: Double, cooldown: Double): Boolean {
        if (!isEnabled || appIsActive) return false
        // `now` is wall-clock time, which can go backward (an NTP sync, a
        // manual clock change). Without the `now >= last` guard, a
        // backward jump makes `now - last` deeply negative, always "under"
        // the cooldown, silently suppressing a genuinely new alert until
        // real time catches back up to where the clock used to read.
        val last = lastNotified[key]
        if (last != null && now >= last && now - last < cooldown) return false
        lastNotified[key] = now
        posted.add(key)
        return true
    }

    companion object {
        /** Whether a notification tag is a sound or word alert posted while away, even one left by a process Android has since killed. */
        fun isAwayAlertTag(tag: String?): Boolean =
            tag != null && (tag.startsWith("sound-") || tag.startsWith("keyword-"))

        /**
         * Whether to ask for notification permission now. Alerts with the
         * screen off are on by default, but the only ask was a skippable
         * onboarding button: skipped, the system never asked, and every
         * locked-phone alert was dropped while Settings showed nothing
         * wrong. [allowed] is null while nobody has answered; a "no" is
         * never asked again.
         */
        fun shouldAskPermission(alertsWhenScreenOff: Boolean, allowed: Boolean?): Boolean =
            alertsWhenScreenOff && allowed == null

        /**
         * What a sound alert looks like on the lock screen, for trying it
         * out from Settings: Focus modes, notification summaries and a muted
         * app can each keep the real ones away, and the time to find that
         * out is not when the doorbell rings.
         */
        val testNotification: AlertNotificationContent
            get() = AlertNotificationContent(
                identifier = "test-alert",
                title = tr("בדיקה: צלצול בדלת", "Test: doorbell"),
                body = tr(
                    "כך נראית התראה של אוזן כשהטלפון בכיס או נעול.",
                    "This is what a notification from Ozen looks like when the phone is in a pocket or locked.",
                ),
                threadIdentifier = "sounds",
                isUrgent = false,
                importance = SoundEvent.Importance.High,
            )

        /**
         * The night page's test: urgent, as a smoke detector is, so it goes
         * the way the page has just set up, through the Emergency alerts
         * that may override Do Not Disturb. The doorbell test goes the
         * ordinary way, which Do Not Disturb silences, so it can't show that.
         */
        val nightTestNotification: AlertNotificationContent
            get() = AlertNotificationContent(
                identifier = "night-test-alert",
                title = tr("בדיקה: גלאי עשן", "Test: smoke detector"),
                body = tr(
                    "כך נראית התראה של אוזן כשהטלפון בכיס או נעול.",
                    "This is what a notification from Ozen looks like when the phone is in a pocket or locked.",
                ),
                threadIdentifier = "sounds",
                isUrgent = true,
                importance = SoundEvent.Importance.Critical,
            )

        private fun rightToLeft(text: String): String =
            CaptionLayout.marked(text)

        private fun isPlainSpace(character: Char): Boolean = character.isWhitespace() && character != '\n' && character != '\r'

        /**
         * [excerpt] with the word that was said in it. A long line was quoted
         * from its start, so the lock screen could show 120 letters of other
         * talk and not the call. A name early in the line still gives its
         * start; otherwise the quote starts a few words before the name.
         */
        internal fun excerpt(text: String, match: KeywordMatch, limit: Int = 120): String {
            val trimmed = text.trim { it.isWhitespace() }
            val word = HebrewText.captionWordStarts(trimmed).getOrNull(match.wordIndex) ?: return excerpt(trimmed, limit)
            // Chinese is written without spaces: the word is the whole run.
            val name = trimmed.indexOf(match.matchedText, word).takeIf { it >= 0 } ?: word
            val before = letterStarts(trimmed.substring(0, name))
            val total = before.size + letterStarts(trimmed.substring(name)).size
            if (total <= limit || before.size + letterStarts(match.matchedText).size <= limit - 20) return excerpt(trimmed, limit)
            val from = minOf(before.size - 40, total - limit).coerceAtLeast(0)
            var start = before.getOrElse(from) { name }
            if (from > 0) {
                val space = trimmed.indexOf(' ', before[from - 1])
                if (space in 0 until name) start = space + 1
            }
            return "…" + excerpt(trimmed.substring(start), limit)
        }

        private fun letterStarts(text: String): List<Int> {
            val boundaries = BreakIterator.getCharacterInstance(Locale.ROOT)
            boundaries.setText(text)
            return generateSequence(boundaries.first()) { boundaries.next() }.takeWhile { it != BreakIterator.DONE && it < text.length }.toList()
        }

        // Notification bodies get cut off by the system anyway; cut at a
        // word so the reader sees whole words and an ellipsis.
        internal fun excerpt(text: String, limit: Int = 120): String {
            val trimmed = text.trim { it.isWhitespace() }
            val boundaries = BreakIterator.getCharacterInstance(Locale.ROOT)
            boundaries.setText(trimmed)
            var clippedEnd = boundaries.first()
            repeat(limit) {
                clippedEnd = boundaries.next()
                if (clippedEnd == BreakIterator.DONE) return trimmed
            }
            if (boundaries.next() == BreakIterator.DONE) return trimmed
            val clipped = trimmed.substring(0, clippedEnd)
            val space = clipped.lastIndexOf(' ')
            val atWord = if (space >= 0) clipped.substring(0, space) else clipped
            return atWord.trim { isPlainSpace(it) } + "…"
        }
    }
}
