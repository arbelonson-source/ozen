package com.arbelonson.ozen

import android.content.Context
import android.content.Intent
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.text.style.TextDirection
import com.arbelonson.ozen.core.HomeServer
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.core.WhisperModelCatalog
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.OzenScreen
import com.arbelonson.ozen.ui.OzenSpacing
import com.arbelonson.ozen.ui.PrimaryButton

internal object HomeServerGuide {
    const val DOWNLOAD_STEP = 2

    val steps: List<Pair<String, String>>
        get() = listOf(
            tr("מחשב מתאים", "A suitable computer") to tr("מחשב Windows בבית עם כרטיס מסך של NVIDIA. לכרטיס המסך צריך להיות לפחות 6 ג׳יגה זיכרון (8 ג׳יגה ומעלה לכתוביות מדויקות יותר). המחשב צריך להיות דלוק כשרוצים לקבל ממנו כתוביות.", "A Windows computer at home with an NVIDIA graphics card of at least 6 GB (8 GB or more for the more accurate captions). It has to be on when captions should come from it."),
            tr("להוריד במחשב את קובץ ההתקנה", "Download the setup file on the computer") to tr("שלחו לעצמכם את הקישור שלמטה (בדוא״ל או בוואטסאפ) ופתחו אותו במחשב. יורד קובץ אחד.", "Send yourself the link below (by email or WhatsApp) and open it on the computer. One file downloads."),
            tr("ללחוץ עליו פעמיים ולענות על השאלות", "Double-click it and answer its questions") to tr("הקובץ בודק קודם שכרטיס המסך מתאים, ואז מתקין הכול לבד (10 עד 30 דקות). אם Windows שואל אם לאפשר לו לפעול, עונים ״כן״. בהמשך הוא ישאל אם להשתמש במחשב גם כשאתם מחוץ לבית.", "It first checks that the graphics card is good enough, then installs everything by itself (10 to 30 minutes). If Windows asks whether to allow it, say yes. It asks whether to use the computer away from home too.") + " " + tr("השאלות שלו כתובות באנגלית: בבית עונים על כולן ״כן״ (Yes). על האחרונה אפשר לענות גם ״לא״ (No): מריצים את ההתקנה שוב אחר כך כדי להוסיף את זה.", "Its questions are in English: at home, answer “Yes” to each. To the last one, “No” is fine too: running the setup again later adds it."),
            tr("לסרוק את קוד ה־QR שעל מסך המחשב", "Scan the QR code on the computer") to tr(
                "פותחים בטלפון את המצלמה או את סורק קודי ה־QR. לוחצים על הקישור של אוזן ומתחברים רק אם השם או הכתובת תואמים למה שמופיע על מסך המחשב. הכתובת וקוד הצימוד מופיעים מתחת לריבוע. אם מקלידים את הכתובת הרגילה ברשת הביתית, הקול נשלח בלי הצפנה. כדי להציג שוב את הקוד, בוחרים בתפריט התחל באפשרות \u2068Ozen\u00A0-\u00A0pair\u00A0a\u00A0phone\u2069.",
                "Use your phone’s camera or QR scanner. Tap the Ozen link and connect only if the name or address matches your computer. The address and pairing code are below the square. Typing a plain home address sends sound without encryption. To show the code again, choose “Ozen - pair a phone” in the Start menu.",
            ),
        )

    fun whenTheComputerIsOff(spoken: UILanguage): String =
        if (WhisperModelCatalog.phoneModelSource(spoken) == null) {
            tr("כשהמחשב כבוי או שאין אליו חיבור, הכתוביות מחכות לו וחוזרות לבד כשהוא זמין שוב.", "When the computer is off or out of reach, captions wait for it and start again by themselves once it answers.")
        } else {
            tr("כשהמחשב כבוי או שאין אליו חיבור, טלפון שהגיבוי כבר הורד אליו ממשיך לכתוב כתוביות לבד, וחוזר למחשב כשהוא זמין שוב. בלי הגיבוי, הכתוביות מחכות למחשב.", "When the computer is off or out of reach, a phone that already has the backup downloaded keeps writing captions by itself, and goes back to the computer once it answers again. Without the backup, captions wait for the computer.")
        }

    fun sendLink(context: Context) {
        val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, HomeServer.setupDownload.toString())
        context.startActivity(Intent.createChooser(send, null))
    }
}

@Composable
internal fun HomeServerGuideScreen(spoken: UILanguage, onClose: () -> Unit) {
    BackHandler(onBack = onClose)
    OzenScreen(title = tr("הכנת המחשב בבית", "Setting up the home computer"), onBack = onClose) {
        Column(
            modifier = Modifier.fillMaxWidth().padding(top = OzenSpacing.Unit, bottom = OzenSpacing.Section),
            verticalArrangement = Arrangement.spacedBy(OzenSpacing.Section),
        ) {
            HomeServerGuide.steps.forEachIndexed { index, (title, text) ->
                val number = index + 1
                Column(verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit)) {
                    Text(
                        "$number. $title",
                        modifier = Modifier.semantics { heading() },
                        style = MaterialTheme.typography.titleMedium.copy(lineBreak = LineBreak.Heading),
                        fontWeight = FontWeight.SemiBold,
                        color = MaterialTheme.colorScheme.primary,
                    )
                    Text(text, style = MaterialTheme.typography.bodyLarge.copy(lineBreak = LineBreak.Paragraph))
                    if (number == HomeServerGuide.DOWNLOAD_STEP) SetupDownload()
                }
            }
            ComputerAvailabilityNotes(spoken)
        }
    }
}

@Composable
private fun SetupDownload() {
    val context = LocalContext.current
    PrimaryButton(
        tr("שליחת קישור ההורדה", "Send the download link"),
        onClick = { HomeServerGuide.sendLink(context) },
        icon = Icons.Rounded.Share,
        modifier = Modifier.fillMaxWidth(),
    )
    SelectionContainer {
        Text(
            HomeServer.setupDownload.toString(),
            modifier = Modifier.fillMaxWidth(),
            fontFamily = FontFamily.Monospace,
            style = MaterialTheme.typography.bodyMedium.copy(textDirection = TextDirection.Ltr),
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}

@Composable
private fun ComputerAvailabilityNotes(spoken: UILanguage) {
    Column(verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit)) {
        HorizontalDivider()
        Text(
            tr("מחשב שנכנס למצב שינה לא עונה, כמו מחשב כבוי. ההתקנה מציעה למנוע ממנו להירדם מעצמו כשהוא מחובר לחשמל.", "A computer that has gone to sleep doesn’t answer, just like one that is off. Setup offers to stop it from falling asleep by itself while it is plugged in."),
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        Text(
            HomeServerGuide.whenTheComputerIsOff(spoken),
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}
