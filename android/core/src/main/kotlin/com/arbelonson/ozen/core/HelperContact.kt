package com.arbelonson.ozen.core

/**
 * The phone number of whoever set up this phone. Several problems tell the
 * reader to ask them for help; with a number saved, that is one button that
 * writes the message.
 *
 * A message and not a call: she can't hear the call.
 */
object HelperContact {
    /** What was typed, as a messages app takes it, or null when it is no phone number. */
    fun dialable(typed: String): String? {
        val number = StringBuilder()
        for (char in typed) {
            when {
                char.isDigit() -> number.append(Character.digit(char, 10))
                char == '+' && number.isEmpty() -> number.append('+')
                char.isLetter() -> return null
            }
        }
        return number.toString().takeIf { it.count(Char::isDigit) in 7..15 }
    }

    /**
     * What to write to them, or null for a problem she can fix herself or
     * that passes. [why] is what stopped the captions, or what has the phone
     * covering for another engine.
     */
    fun problem(why: EngineUnavailability?): String? = when (why?.kind) {
        EngineUnavailability.Kind.CloudKeyNeeded ->
            if (why.cloudKeyWasRejected) CloudKeyCheck.Rejected.message else tr("התמלול בענן לא מוגדר", "Cloud transcription isn’t set up")
        EngineUnavailability.Kind.CloudOutOfCredit -> tr("נגמר הקרדיט לתמלול בענן", "Cloud transcription’s budget ran out")
        EngineUnavailability.Kind.ModelNotOnDevice -> CaptionProblemText.modelNotOnDevice()
        EngineUnavailability.Kind.HomeServerRejected -> HomeServer.rejectionTitle(why.detail)
        EngineUnavailability.Kind.HomeServerUnreachable -> if (HomeServer.missingAddress(why)) HomeServer.rejectionTitle(why.detail) else null
        else -> null
    }

    fun message(problem: String): String =
        tr("אפשר לעזור לי עם אוזן בטלפון שלי? כתוב שם: %1", "Can you help me with Ozen on my phone? It says: %1", listOf(problem))

    fun buttonTitle(): String = tr("לכתוב למי שהגדיר את הטלפון", "Text whoever set up the phone")

    /** Opens the messages app with the message written and not yet sent. */
    fun messageUrl(typed: String, problem: String): String? {
        val number = dialable(typed) ?: return null
        val body = java.net.URLEncoder.encode(message(problem), "UTF-8").replace("+", "%20").replace("*", "%2A").replace("%7E", "~")
        return "sms:$number?body=$body"
    }
}
