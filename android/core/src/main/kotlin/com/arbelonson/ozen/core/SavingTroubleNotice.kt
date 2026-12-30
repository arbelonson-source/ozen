package com.arbelonson.ozen.core

class SavingTroubleNotice {
    var isFailing: Boolean = false
        private set
    var settingsUnreadable: Boolean = false
        private set
    var onlyUnreadable: Boolean = false
        private set
    private var isDismissed: Boolean = false
    private var settingsSavesSeen: Int = 0
    private var settingsWereReset: Boolean = false
    private var isResetDismissed: Boolean = false

    val shouldShow: Boolean get() = if (isFailing) !isDismissed else showsReset && !isResetDismissed

    val showsReset: Boolean get() = settingsWereReset && !isFailing

    fun update(
        settingsFailed: Boolean,
        historyFailed: Boolean,
        settingsUnreadable: Boolean = false,
        settingsSavesThatWorked: Int = settingsSavesSeen,
        settingsWereReset: Boolean = false,
    ) {
        this.settingsWereReset = settingsWereReset
        val failing = settingsFailed || historyFailed || settingsUnreadable
        if (!failing || (settingsSavesThatWorked != settingsSavesSeen && !historyFailed)) isDismissed = false
        if (!historyFailed) settingsSavesSeen = settingsSavesThatWorked
        isFailing = failing
        this.settingsUnreadable = settingsUnreadable && !historyFailed
        onlyUnreadable = this.settingsUnreadable && !settingsFailed
    }

    val shownTitle: String get() = titleFor(onlyUnreadable, showsReset)

    val shownDetail: String get() = detailFor(settingsUnreadable, showsReset)

    fun dismiss() {
        if (showsReset) isResetDismissed = true else isDismissed = true
    }

    companion object {
        val title: String get() = tr("השמירה בטלפון נכשלה", "Saving on the phone failed")
        val detail: String
            get() = tr(
                "כנראה שהטלפון מלא. שיחות והגדרות חדשות לא יישמרו עד שיתפנה מקום. בקשו ממי שעוזר לכם עם הטלפון לפנות מקום (הגדרות ← אחסון).",
                "The phone is probably full. New conversations and settings won’t be saved until space frees up. Ask whoever helps you with the phone to free some (Settings → Storage).",
            )

        fun titleFor(onlyUnreadable: Boolean, showsReset: Boolean = false): String =
            if (showsReset) resetTitle else if (onlyUnreadable) unreadableSettingsTitle else title

        val resetTitle: String get() = tr("ההגדרות אופסו", "Settings were reset")

        val resetDetail: String
            get() = tr(
                "לא ניתן היה לפתוח את ההגדרות השמורות. כדאי לבדוק את הקולות וההתראות. ייתכן ששוב יופיעו כתוביות של קולות שהוסתרו.",
                "Ozen couldn’t open your saved settings. Check voices and alerts. Hidden voices may appear in captions again.",
            )

        val unreadableSettingsTitle: String get() = tr("כרגע אי אפשר לקרוא את ההגדרות השמורות", "Saved settings can’t be read right now")

        fun detailFor(settingsUnreadable: Boolean, showsReset: Boolean = false): String =
            if (showsReset) resetDetail else if (settingsUnreadable) unreadableSettingsDetail else detail

        val unreadableSettingsDetail: String
            get() = tr(
                "האפליקציה לא מצליחה לקרוא כרגע את ההגדרות השמורות. הן לא אבדו: עד שאפשר יהיה לקרוא אותן, האפליקציה משתמשת בהגדרות הרגילות. שינויים שעושים עכשיו נשארים כל עוד האפליקציה פתוחה, ונשמרים עם השינוי הבא כשאפשר יהיה לקרוא אותן.",
                "Ozen can’t read its saved settings right now. They aren’t lost: until it can, Ozen uses the standard settings. Changes made now stay while Ozen is open, and are saved with the next change once it can read them.",
            )
    }
}
