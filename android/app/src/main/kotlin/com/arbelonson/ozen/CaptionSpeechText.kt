package com.arbelonson.ozen

import androidx.compose.ui.semantics.SemanticsPropertyReceiver
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.text
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.intl.Locale
import androidx.compose.ui.text.intl.LocaleList
import androidx.compose.ui.text.withStyle
import com.arbelonson.ozen.core.CaptionAnnouncer
import com.arbelonson.ozen.core.CaptionSpeechLanguage

object CaptionSpeechText {
    fun label(whole: String, caption: String, tag: String): AnnotatedString {
        val at = if (caption.isEmpty()) -1 else whole.lastIndexOf(caption)
        if (at < 0) return AnnotatedString(whole)
        return buildAnnotatedString {
            append(whole.substring(0, at))
            withStyle(SpanStyle(localeList = LocaleList(Locale(tag)))) { append(caption) }
            append(whole.substring(at + caption.length))
        }
    }

    fun tag(basis: String, languageCode: String): String? =
        CaptionSpeechLanguage.bcp47(basis, languageCode).takeUnless { CaptionSpeechLanguage.sameVoice(it, java.util.Locale.getDefault().toLanguageTag()) }

    fun line(whole: String, caption: String, languageCode: String): AnnotatedString {
        val tag = tag(caption, languageCode) ?: return AnnotatedString(whole)
        return label(whole, caption, tag)
    }

    fun announcement(pieces: List<CaptionAnnouncer.Piece>, languageCode: String): AnnotatedString =
        buildAnnotatedString {
            for (piece in pieces) {
                val tag = if (piece.isCaption) tag(piece.text, piece.languageCode ?: languageCode) else null
                append(if (tag == null) AnnotatedString(piece.text) else label(piece.text, piece.text, tag))
            }
        }

    fun speak(scope: SemanticsPropertyReceiver, whole: String, caption: String, languageCode: String, basis: String = caption, describe: Boolean = true) {
        val tag = tag(basis, languageCode)
        when {
            tag != null -> scope.text = label(whole, caption, tag)
            describe -> scope.contentDescription = whole
        }
    }
}
