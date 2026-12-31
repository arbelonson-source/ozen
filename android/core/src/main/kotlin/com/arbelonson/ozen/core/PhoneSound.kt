package com.arbelonson.ozen.core

object PhoneSound {
    const val UID = "ozen:phone-sound"
    const val FIRST_API = 29

    val entry: AudioInputDescriptor
        get() = AudioInputDescriptor(UID, tr("הקול שמתנגן בטלפון", "Sound playing on this phone"), AudioPortType.Other)

    val summary: String
        get() = tr(
            "סרטונים וקולות אחרים שמתנגנים בטלפון. בזמן שיחות ובחלק מהאפליקציות האפשרות הזאת חסומה. אנדרואיד יבקש אישור לשיתוף המסך. אוזן קולטת רק את הקול עד שהכתוביות נעצרות. אם משתמשים בשירות ענן או במחשב הביתי לכתוביות, גם הקול הזה נשלח לשם.",
            "Videos and other sound playing on this phone. Calls and some apps block this. Android asks to share the screen. Ozen takes only the sound until captions stop. If you use a cloud service or home computer for captions, it receives this audio too.",
        )

    val stoppedNotice: String
        get() = tr("ההאזנה לקול מהטלפון הופסקה. חזרה למיקרופון.", "Stopped listening to the phone’s sound. Back to the microphone.")

    fun inputs(real: List<AudioInputDescriptor>, sdk: Int): List<AudioInputDescriptor> = if (sdk >= FIRST_API) real + entry else real

    fun isPhoneSound(uid: String?): Boolean = uid == UID
}

class PhoneSoundListening {
    @Volatile
    var active: Boolean = false
        private set
    private var returnTo: String? = null

    @Volatile
    var microphoneOnly: Boolean = false

    val heard: Boolean get() = active && !microphoneOnly

    val heedsMicrophoneSilence: Boolean get() = !heard

    fun takes(silenced: Boolean): Boolean = !silenced || heedsMicrophoneSilence

    fun microphone(selected: String?): String? = if (active) returnTo else selected

    fun begin(from: String?) {
        active = true
        returnTo = from
    }

    fun projectionStopped(): Stop? = if (active) Stop(leave()) else null

    fun leave(): String? {
        if (!active) return null
        active = false
        return returnTo.also { returnTo = null }
    }

    data class Stop(val returnTo: String?)
}
