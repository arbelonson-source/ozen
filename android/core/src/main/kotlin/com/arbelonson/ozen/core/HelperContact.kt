package com.arbelonson.ozen.core

object HelperContact {
    fun dialable(typed: String): String? {
        val number = StringBuilder()
        var index = 0
        while (index < typed.length) {
            val code = typed.codePointAt(index)
            index += Character.charCount(code)
            when {
                Character.isDigit(code) -> number.append(Character.digit(code, 10))
                code == '+'.code && number.isEmpty() -> number.append('+')
                Character.isSpaceChar(code) || code == 9 || Character.getType(code) == Character.DASH_PUNCTUATION.toInt() -> continue
                code == 0x061C || code in 0x200E..0x200F || code in 0x202A..0x202E || code in 0x2066..0x2069 -> continue
                code == '('.code || code == ')'.code || code == '.'.code -> continue
                else -> return null
            }
        }
        return number.toString().takeIf { it.count(Char::isDigit) in 7..15 }
    }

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

    fun messageUrl(typed: String, problem: String): String? {
        val number = dialable(typed) ?: return null
        val body = java.net.URLEncoder.encode(message(problem), "UTF-8").replace("+", "%20").replace("*", "%2A").replace("%7E", "~")
        return "sms:$number?body=$body"
    }
}
