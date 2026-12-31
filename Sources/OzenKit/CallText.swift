import Foundation

public enum CallText {
    public static var section: String { tr("שיחות", "Calls") }
    public static var notForEmergencies: String { tr("לא למקרי חירום: שיחה עלולה לא לצלצל, או להתנתק.", "Not for emergencies: a call can fail to ring, or cut off.") }
    public static var quietAtNight: String { tr("כשפועלות רק התראות צליל, למשל בלילה, שיחות לא מצלצלות.", "While only sound alerts are on, as during the night, calls don’t ring.") }
    public static var connectingComputer: String { tr("מתחברים למחשב בבית…", "Connecting to the home computer…") }
    public static var waitingForComputer: String { tr("המחשב בבית לא עונה, ולכן אי אפשר להתקשר אליכם עכשיו. אוזן ממשיכה לנסות.", "The home computer isn’t answering, so nobody can call you now. Ozen keeps trying.") }
    public static var computerNeedsUpdate: String { tr("כדי להעביר שיחות, המחשב בבית צריך אוזן חדשה יותר.", "The home computer needs a newer Ozen to carry calls.") }
    public static var needsAwayAddress: String { tr("כתובת המחשב הזו עובדת רק בבית. לשיחות צריך את הכתובת שמתחילה ב־wss:// ועובדת מכל מקום.", "This computer address works only at home. Calls need the one that starts with wss://, which works from anywhere.") }
    public static var noComputer: String { tr("עדיין אין מחשב בבית שמחובר לטלפון הזה, והשיחות עוברות דרכו.", "No home computer is paired with this phone yet, and calls go through it.") }
    public static var soundsOnlyNow: String { tr("עכשיו פועלות רק התראות צליל, ולכן שיחות לא מצלצלות.", "Only sound alerts are on now, so calls don’t ring.") }
    public static var notificationsOff: String { tr("ההתראות של אוזן כבויות, ולכן שיחה נראית רק כשאוזן על המסך.", "Notifications are off for Ozen, so a call shows only while Ozen is on the screen.") }
    public static var quietHours: String { tr("בשעות השקט, שיחה נראית רק כשאוזן על המסך.", "During quiet hours, a call shows only while Ozen is on the screen.") }
    public static func shareMessage(_ text: String) -> String { tr("אפשר להתקשר אליי בקישור הפרטי הזה. מקישים עליו ומדברים, והדברים מופיעים כטקסט בטלפון שלי. נא לא להעביר אותו הלאה: %1", "Call me with this private link. Tap it and talk, and your words appear as text on my phone. Please don’t pass it on: %1", args: ["\(text)"]) }
    public static var newLink: String { tr("יצירת קישור חדש", "Make a new link") }
    public static var newLinkQuestion: String { tr("ליצור קישור חדש?", "Make a new link?") }
    public static var newLinkWarning: String { tr("הקישור הישן יפסיק לעבוד מיד, אצל כל מי שקיבל אותו. את החדש צריך לשלוח שוב.", "The old link stops working at once, for everyone who has it. The new one needs to be sent again.") }
    public static var newLinkReady: String { tr("הקישור החדש מוכן. הישן כבר לא עובד.", "The new link is ready. The old one no longer works.") }
    public static var makingNewLink: String { tr("יוצרים קישור חדש…", "Making a new link…") }
    public static var shownName: String { tr("השם שמוצג למי שמתקשר", "Name callers see") }
    public static var shownNameNote: String { tr("מופיע בדף של מי שמתקשר אחרי שעונים. אפשר להשאיר ריק, ואז לא יוצג שם.", "It appears on the caller’s page once you answer. Leave it empty to show no name.") }
    public static var showHeard: String { tr("להראות למי שמתקשר מה אוזן הבינה", "Show callers what Ozen understood") }
    public static var showHeardNote: String { tr("המתקשרים רואים את הדברים שלהם כפי שאוזן כתבה אותם, ויכולים לחזור על מילה שגויה. שום דבר אחר מהכתוביות שלכם לא מוצג.", "Callers see their own words as Ozen wrote them, and can repeat a wrong one. Nothing else from your captions is shown.") }
    public static var ringing: String { tr("שיחה נכנסת", "Someone is calling") }
    public static func typedName(_ text: String) -> String { tr("השם שהוקלד: %1", "Name they typed: %1", args: ["\(text)"]) }
    public static var noName: String { tr("לא הוקלד שם", "No name was typed") }
    public static var answer: String { tr("לענות", "Answer") }
    public static var decline: String { tr("לדחות", "Decline") }
    public static var openToAnswer: String { tr("כדי לענות, פתחו את אוזן.", "Open Ozen to answer.") }
    public static var missed: String { tr("שיחה שלא נענתה", "Missed call") }
    public static func callWithTyped(_ text: String) -> String { tr("שיחה עם ״%1״", "Call with “%1”", args: ["\(text)"]) }
    public static func historyTitle(_ text: String) -> String { tr("שיחה עם %1", "Call with %1", args: ["\(text)"]) }
    public static var callByLink: String { tr("שיחה דרך קישור", "Call by link") }
    public static var connecting: String { tr("מחברים את השיחה…", "Connecting the call…") }
    public static var microphoneOn: String { tr("המיקרופון פועל", "Microphone on") }
    public static var microphoneOff: String { tr("המיקרופון כבוי", "Microphone off") }
    public static var turnMicrophoneOff: String { tr("כיבוי המיקרופון", "Turn the microphone off") }
    public static var turnMicrophoneOn: String { tr("הפעלת המיקרופון", "Turn the microphone on") }
    public static var hangUp: String { tr("ניתוק", "Hang up") }
    public static var quietLine: String { tr("הקו שקט", "The line is quiet") }
    public static var endsSoon: String { tr("השיחה תסתיים בעוד דקה, אחרי ארבע שעות.", "The call ends in a minute, after four hours.") }
    public static var listeningToCall: String { tr("מאזינה לשיחה", "Listening to the call") }
    public static func speakerInCall(_ text: String) -> String { tr("%1 (בשיחה)", "%1 (in the call)", args: ["\(text)"]) }
    public static var unnamedSpeaker: String { tr("הצד השני בשיחה", "The caller") }
    public static var sayTitle: String { tr("להגיד בשיחה", "Say in the call") }
    public static var sayNote: String { tr("מה ששולחים מופיע אצל מי שמתקשר, וגם מוקרא בקול.", "The caller sees what you send, and hears it read aloud.") }
    public static var sayPrompt: String { tr("הקלידו מה להגיד בשיחה…", "Type what to tell the caller…") }
    public static var send: String { tr("שליחה", "Send") }
    public static func sent(_ text: String) -> String { tr("נשלח: %1", "Sent: %1", args: ["\(text)"]) }
    public static func sendAgain(_ text: String) -> String { tr("שליחה חוזרת: %1", "Send again: %1", args: ["\(text)"]) }
    public static func tooLong(_ text: String) -> String { tr("אפשר לשלוח עד %1 תווים בכל פעם.", "Up to %1 characters can be sent at once.", args: ["\(text)"]) }
    public static var ended: String { tr("השיחה הסתיימה", "Call ended") }
    public static var callerLeft: String { tr("בצד השני ניתקו.", "The caller hung up.") }
    public static var youHungUp: String { tr("ניתקתם.", "You hung up.") }
    public static var youDeclined: String { tr("דחיתם את השיחה.", "You declined the call.") }
    public static var newLinkOffer: String { tr("לא יודעים מי זה היה? קישור חדש עוצר שיחות מהקישור הישן.", "Don’t know who it was? A new link stops calls from the old one.") }
    public static var answeredElsewhere: String { tr("ענו לשיחה בטלפון אחר.", "Answered on another phone.") }
    public static var phoneCallCameIn: String { tr("נכנסה שיחת טלפון, ולכן השיחה הזו הסתיימה.", "A phone call came in, so this call ended.") }
    public static var captionsStopped: String { tr("הכתוביות נעצרו, ולכן השיחה הסתיימה.", "Captions stopped, so the call ended.") }
    public static var takeCalls: String { tr("לקבל שיחות באוזן", "Take calls in Ozen") }
    public static var intro: String { tr("שיחות מצלצלות כאן, והדברים של מי שמתקשר מופיעים ככתוביות. אפשר לקבל אותן במספר שלכם, או דרך קישור פרטי.", "Calls ring here, and the caller’s words appear as captions. They can come to your own number, or through a private link.") }
    public static var privacy: String { tr("הדברים של מי שמתקשר מופיעים כטקסט בטלפון הזה, ונשמרים בהיסטוריה כשהשמירה פועלת. בתמלול בענן, הקול נשלח לאותו שירות מקוון.", "The caller’s words appear as text on this phone, and are saved in History while saving is on. With cloud transcription, the caller’s voice is sent to that online service.") }
    public static var lineLost: String { tr("החיבור נותק. אפשר להתקשר אליכם שוב.", "The connection was lost. The caller can call again.") }
    public static var ownNumber: String { tr("המספר שלכם", "Your own number") }
    public static var providerCharges: String { tr("הספק גובה תשלום על המספר. אוזן רק מקבלת שיחות ואף פעם לא מתקשרת.", "The provider charges for the number. Ozen only takes calls and never makes them.") }
    public static var beforeForwarding: String { tr("לפני שמתחילים", "Before you start") }
    public static var forwardingOpen: String { tr("ב־iPhone, פתחו הגדרות ← יישומים ← טלפון.", "On the iPhone, open Settings → Apps → Phone.") }
    public static var forwardingTurnOn: String { tr("הקישו על הפניית שיחות והפעילו אותה. אם יש שני קווים, בחרו את הקו.", "Tap Call Forwarding and turn it on. If there are two lines, choose the line.") }
    public static var forwardingNumber: String { tr("הקישו על העברה אל, והקלידו את המספר שקיבלתם מהספק. אחר כך חזרו אחורה.", "Tap Forward To and type the number your provider gave you. Then go back.") }
    public static var forwardingStop: String { tr("כדי לכבות", "To turn it off") }
    public static var forwardingTurnOff: String { tr("חזרו לאותו מסך וכבו את הפניית שיחות. השיחות יצלצלו שוב ב־iPhone כרגיל.", "Go back to the same screen and turn off Call Forwarding. Calls ring on the iPhone again as usual.") }
    public static var forwardingMissing: String { tr("אם האפשרות הזו לא מופיעה, פנו לחברת הטלפון.", "If this option isn’t there, ask your phone company.") }
    public static var callLink: String { tr("קישור לשיחות", "Call link") }
    public static var shareLink: String { tr("שיתוף הקישור", "Share the link") }
    public static var linkIntro: String { tr("בני משפחה או חברים מקישים על הקישור הפרטי שלכם בכל דפדפן, ומדברים. אוזן מצלצלת כאן.", "Relatives or friends tap your private link in any browser and talk. Ozen rings here.") }
    public static var linkNeeds: String { tr("צריך מחשב בבית שמחובר לאוזן, בכתובת שעובדת גם מחוץ לבית. המחשב מעביר את השיחה ולא מקליט אותה.", "It needs a home computer paired with Ozen, at an address that works away from home. The computer carries the call and doesn’t record it.") }
    public static var unknownNumber: String { tr("מספר לא ידוע", "Unknown number") }
    public static var callFromUnknown: String { tr("שיחה ממספר לא ידוע", "Call from an unknown number") }
    public static var turnOffForwardingToo: String { tr("אם השיחות עדיין מופנות לכאן, צריך לכבות גם את ההפניה. אחרת השיחות המופנות לא יגיעו אליכם.", "If calls are still forwarded here, turn that off too. Otherwise the forwarded calls won’t reach you.") }
    public static var forwardingCost: String { tr("שיחות מופנות עלולות להשתמש בדקות מהחבילה שלכם, ולעלות כסף נוסף אם המספר בחו״ל. כדאי לשאול את חברת הטלפון.", "Forwarded calls may use minutes from your plan, and can cost extra to a number abroad. Ask your phone company.") }
    public static var ready: String { tr("הכול מוכן לשיחות.", "Ready for calls.") }
    public static var forHelper: String { tr("העמוד הזה מיועד למי שמגדיר את הטלפון. מגדירים פעם אחת.", "This page is for whoever sets up the phone. It’s done once.") }
    public static var ownNumberNeeds: String { tr("קודם צריך מספר נוסף מספק טלפון באינטרנט, ולחבר אותו לאוזן במחשב בבית. אחר כך מפנים אליו את כל השיחות.", "First get a second number from an internet phone provider and connect it to Ozen on the home computer. Then forward all calls to it.") }
    public static var forwardingTitle: String { tr("איך מפנים את כל השיחות לאוזן", "How to forward all calls to Ozen") }
    public static var simpleScreen: String { tr("מסך שיחה פשוט", "Simple call screen") }
    public static var simpleScreenNote: String { tr("בשיחה מופיעים רק מי מתקשר, כתוביות גדולות מאוד וכפתור אחד לניתוק. אחריה הכול חוזר להיות כמו קודם.", "A call shows only who is calling, very large captions and one button to hang up. After it, everything is back as it was.") }
    public static var ownNumberIntro: String { tr("כולם ממשיכים להתקשר למספר הרגיל. ה־iPhone מצלצל כרגיל, ואחרי שעונים מופיעות המילים.", "Everyone keeps calling the usual number. The iPhone rings as usual, and after the call is answered the words appear.") }
    public static var onlyWhileOpen: String { tr("שיחה דרך הקישור מצלצלת רק כשאוזן פתוחה או מאזינה. שיחות שהגיעו כשהייתה סגורה לא מופיעות כאן.", "A call through the link rings only while Ozen is open or listening. Calls that came while it was closed aren’t shown here.") }
    public static var forwardingTry: String { tr("בקשו ממישהו להתקשר למספר הרגיל, וענו לשיחה.", "Ask someone to call the usual number, and answer the call.") }
    public static var computerDown: String { tr("כל השיחות עוברות דרך המחשב בבית. כשהוא או האינטרנט שלו לא פועלים, אי אפשר להתקשר לטלפון הזה.", "Every call goes through the home computer. While it or its internet is down, this phone can’t be called.") }
    public static var wordsWillAppear: String { tr("השיחה מחוברת. המילים יופיעו כאן.", "Connected. Words will appear here.") }
    public static var wordsOnTheirWay: String { tr("השיחה מחוברת. עוד רגע המילים יופיעו.", "Connected. One moment, the words are coming.") }
    public static var sayNoteLine: String { tr("הטלפון אומר את זה בקול, ומי שמתקשר שומע דרך המיקרופון.", "The phone says it out loud, and the caller hears it through the microphone.") }
    public static var noWords: String { tr("השיחה מחוברת, אבל אין מילים כרגע.", "Connected, but there are no words right now.") }
    public static var noWordsMicrophone: String { tr("לאוזן אין הרשאה למיקרופון.", "Ozen isn’t allowed to use the microphone.") }
    public static var noWordsInternet: String { tr("אין אינטרנט.", "There’s no internet.") }
    public static var noWordsComputer: String { tr("המחשב בבית לא עונה.", "The home computer isn’t answering.") }
    public static var noWordsOther: String { tr("הכתוביות לא פועלות.", "Captions aren’t working.") }
    public static var nobodySpeaks: String { tr("אף אחד לא מדבר כרגע.", "Nobody is speaking right now.") }
    public static var connectionLost: String { tr("החיבור נותק.", "The connection was lost.") }
    public static var roomUnheard: String { tr("אוזן לא שומעת את החדר כרגע.", "Ozen can’t hear the room right now.") }
    public static var roomUnheardAlerts: String { tr("ההתראות על צלילים כבויות עד שהיא תשמע שוב.", "Sound alerts are off until it can.") }
    public static var connected: String { tr("השיחה התחברה.", "The call is connected.") }
    public static var callerHears: String { tr("שומעים אתכם.", "The caller can hear you.") }
    public static var ownNumberNotReady: String { tr("הטלפון הזה עוד לא מוכן לצלצל בשיחות רגילות, ולכן עוד מוקדם להפנות אליו שיחות. כשהוא יהיה מוכן, ההוראות יופיעו כאן.", "This phone isn’t ready to ring for ordinary calls yet, so it’s too early to forward calls to it. The steps will appear here once it is.") }
    public static var newLinkUnconfirmed: String { tr("עוד אין אישור שהקישור הוחלף. בדקו שהמחשב בבית פועל.", "There’s no confirmation yet that the link was changed. Check that the home computer is on.") }
    public static var sayNoteLineMuted: String { tr("המיקרופון כבוי. הטלפון אומר את זה בקול, אבל מי שמתקשר לא שומע.", "The microphone is off. The phone says it out loud, but the caller doesn’t hear it.") }
    public static var answerHint: String { tr("עונה לשיחה. הדברים של מי שמתקשר יופיעו כאן.", "Answers the call. The caller’s words appear here.") }
    public static var callerUnheard: String { tr("לא שומעים אתכם כרגע.", "The caller can’t hear you right now.") }
    public static var microphoneForCalls: String { tr("מי שמתקשר שומע אתכם דרך המיקרופון, וצריך לאשר אותו פעם אחת.", "Callers hear you through the microphone. It has to be allowed once.") }
    public static var microphoneRefused: String { tr("לאוזן אין הרשאה למיקרופון, ולכן לא ישמעו אתכם בשיחות.", "Ozen isn’t allowed to use the microphone, so callers won’t hear you.") }
    public static var goOn: String { tr("המשך", "Continue") }
    public static var callerVoice: String { tr("הקול של מי שמתקשר", "The caller’s voice") }
    public static var callerVoiceEar: String { tr("ליד האוזן", "At the ear") }
    public static var callerVoiceLoud: String { tr("ברמקול", "On the loudspeaker") }
    public static var callerVoiceNone: String { tr("בלי קול", "No voice") }
    public static var callerVoiceNote: String { tr("הכתוביות מופיעות בכל מקרה. ״ליד האוזן״ הוא גם באוזניות ובמכשירי שמיעה. ברמקול שומעים גם מי שנמצאים מסביב.", "Captions appear either way. At the ear includes headphones and hearing aids. On the loudspeaker, people nearby hear it too.") }
    public static var staysTitle: String { tr("כמה זמן מסך השיחה נשאר בסוף", "How long the call screen stays after a call") }
    public static var staysNot: String { tr("בכלל לא", "Not at all") }
    public static var staysFive: String { tr("5 שניות", "5 seconds") }
    public static var staysTen: String { tr("10 שניות", "10 seconds") }
    public static var staysThirty: String { tr("30 שניות", "30 seconds") }
    public static var staysMinute: String { tr("דקה אחת", "1 minute") }
    public static var staysUntilClosed: String { tr("עד שסוגרים אותו", "Until it’s closed") }
    public static var writtenInEndedCall: String { tr("הטקסט הזה נכתב בשיחה שהסתיימה. כדי לשלוח אותו בשיחה הזאת, שנו בו משהו.", "This was typed in a call that has ended. To send it in this call, change something in it.") }
    public static var microphoneAfterCall: String { tr("אפשר לאשר את המיקרופון אחרי השיחה.", "You can allow the microphone after the call.") }
}
