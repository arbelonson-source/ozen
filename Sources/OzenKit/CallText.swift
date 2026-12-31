import Foundation

public enum CallText {
    public static var section: String { tr("שיחות", "Calls") }
    public static var notForEmergencies: String { tr("לא למקרי חירום: שיחה עלולה לא לצלצל, או להתנתק.", "Not for emergencies: a call can fail to ring, or cut off.") }
    public static var quietAtNight: String { tr("כשפועלות רק התראות צליל, למשל בלילה, שיחות לא מצלצלות.", "While only sound alerts are on, as during the night, calls don’t ring.") }
    public static var ready: String { tr("הכול מוכן, ואפשר להתקשר אליכם עם הקישור.", "Ready. Anyone with your link can call you.") }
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
    public static var newLinkFailed: String { tr("הקישור לא הוחלף. בדקו את המחשב בבית ונסו שוב.", "The link wasn’t changed. Check the home computer and try again.") }
    public static var shownName: String { tr("השם שמוצג למי שמתקשר", "Name callers see") }
    public static var shownNameNote: String { tr("מופיע בדף של מי שמתקשר אחרי שעונים. אפשר להשאיר ריק, ואז לא יוצג שם.", "It appears on the caller’s page once you answer. Leave it empty to show no name.") }
    public static var showHeard: String { tr("להראות למי שמתקשר מה אוזן הבינה", "Show callers what Ozen understood") }
    public static var showHeardNote: String { tr("המתקשרים רואים את הדברים שלהם כפי שאוזן כתבה אותם, ויכולים לחזור על מילה שגויה. שום דבר אחר מהכתוביות שלכם לא מוצג.", "Callers see their own words as Ozen wrote them, and can repeat a wrong one. Nothing else from your captions is shown.") }
    public static var ringing: String { tr("שיחה נכנסת", "Someone is calling") }
    public static func typedName(_ text: String) -> String { tr("השם שהוקלד: %1", "Name they typed: %1", args: ["\(text)"]) }
    public static var noName: String { tr("לא הוקלד שם", "No name was typed") }
    public static var answer: String { tr("לענות", "Answer") }
    public static var decline: String { tr("לדחות", "Decline") }
    public static var answerHint: String { tr("ישמעו אתכם אחרי שהשיחה תתחבר", "The caller hears you once the call connects") }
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
    public static var connected: String { tr("השיחה התחברה, ושומעים אתכם.", "The call is connected. The caller can hear you.") }
    public static var listeningToCall: String { tr("מאזינה לשיחה", "Listening to the call") }
    public static var pauseEndsCall: String { tr("השהיה וסיום השיחה", "Pause and end the call") }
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
    public static var stateConnected: String { tr("מחובר", "Connected") }
    public static var stateConnecting: String { tr("מתחברים…", "Connecting…") }
    public static var stateNotConnected: String { tr("לא מחובר", "Not connected") }
    public static var stateWrongLogin: String { tr("פרטים שגויים", "Wrong login") }
    public static var stateNotSetUp: String { tr("לא הוגדר", "Not set up") }
    public static var ownNumber: String { tr("המספר שלכם", "Your own number") }
    public static var ownNumberIntro: String { tr("מתקשרים אליכם למספר הרגיל, והשיחה מצלצלת באוזן עם כתוביות. לשם כך צריך מספר נוסף מספק טלפון באינטרנט (SIP), ומפנים אליו את השיחות. אוזן בטלפון הזה עונה בו, בלי מחשב בבית.", "People call your usual number, and the call rings in Ozen with captions. For that you need a second number from an internet phone provider (SIP), and you forward your calls to it. Ozen on this phone answers it, with no home computer.") }
    public static var providerCharges: String { tr("הספק גובה תשלום על המספר. אוזן רק מקבלת שיחות ואף פעם לא מתקשרת.", "The provider charges for the number. Ozen only takes calls and never makes them.") }
    public static var providerLogin: String { tr("פרטי ההתחברות מהספק", "Login from the provider") }
    public static var server: String { tr("שרת", "Server") }
    public static var userName: String { tr("שם משתמש", "User name") }
    public static var password: String { tr("סיסמה", "Password") }
    public static var newPassword: String { tr("סיסמה חדשה במקום השמורה", "New password instead of the saved one") }
    public static var saveLogin: String { tr("שמירה והתחברות", "Save and connect") }
    public static var loginSaved: String { tr("פרטי ההתחברות שמורים, ורק בטלפון הזה", "The login is saved, only on this phone") }
    public static var loginNotSaved: String { tr("פרטי ההתחברות לא נשמרו בטלפון. נסו שוב.", "The login wasn’t saved on the phone. Try again.") }
    public static var deleteLogin: String { tr("מחיקת פרטי ההתחברות", "Delete the login") }
    public static var deleteLoginQuestion: String { tr("למחוק את פרטי ההתחברות?", "Delete the login?") }
    public static var lineNotSetUp: String { tr("הזינו את השרת, שם המשתמש והסיסמה שקיבלתם מהספק.", "Enter the server, user name and password your provider gave you.") }
    public static var lineConnecting: String { tr("מתחברים לספק…", "Connecting to the provider…") }
    public static var lineConnected: String { tr("מחובר. שיחות שמופנות למספר הזה מצלצלות באוזן.", "Connected. Calls forwarded to this number ring in Ozen.") }
    public static var lineWrongLogin: String { tr("הספק לא קיבל את שם המשתמש או את הסיסמה. בדקו אותם ושמרו שוב.", "The provider didn’t accept the user name or password. Check them and save again.") }
    public static var lineUnreachable: String { tr("אין חיבור לספק. בדקו את שם השרת ואת האינטרנט. אוזן ממשיכה לנסות.", "Can’t reach the provider. Check the server name and the internet connection. Ozen keeps trying.") }
    public static var beforeForwarding: String { tr("לפני שמתחילים", "Before you start") }
    public static var forwardingOpen: String { tr("ב־iPhone, פתחו הגדרות ← יישומים ← טלפון.", "On the iPhone, open Settings → Apps → Phone.") }
    public static var forwardingTurnOn: String { tr("הקישו על הפניית שיחות והפעילו אותה. אם יש שני קווים, בחרו את הקו.", "Tap Call Forwarding and turn it on. If there are two lines, choose the line.") }
    public static var forwardingNumber: String { tr("הקישו על העברה אל, והקלידו את המספר שקיבלתם מהספק. אחר כך חזרו אחורה.", "Tap Forward To and type the number your provider gave you. Then go back.") }
    public static var forwardingTry: String { tr("השאירו את אוזן פתוחה, ובקשו ממישהו להתקשר למספר הרגיל שלכם.", "Keep Ozen open, and ask someone to call your usual number.") }
    public static var forwardingStop: String { tr("כדי לכבות", "To turn it off") }
    public static var forwardingTurnOff: String { tr("חזרו לאותו מסך וכבו את הפניית שיחות. השיחות יצלצלו שוב ב־iPhone כרגיל.", "Go back to the same screen and turn off Call Forwarding. Calls ring on the iPhone again as usual.") }
    public static var forwardingMissing: String { tr("אם האפשרות הזו לא מופיעה, פנו לחברת הטלפון.", "If this option isn’t there, ask your phone company.") }
    public static var callLink: String { tr("קישור לשיחות", "Call link") }
    public static var shareLink: String { tr("שיתוף הקישור", "Share the link") }
    public static var linkIntro: String { tr("בני משפחה או חברים מקישים על הקישור הפרטי שלכם בכל דפדפן, ומדברים. אוזן מצלצלת כאן.", "Relatives or friends tap your private link in any browser and talk. Ozen rings here.") }
    public static var linkNeeds: String { tr("צריך מחשב בבית שמחובר לאוזן, בכתובת שעובדת גם מחוץ לבית. המחשב מעביר את השיחה ולא מקליט אותה.", "It needs a home computer paired with Ozen, at an address that works away from home. The computer carries the call and doesn’t record it.") }
    public static func callerNumber(_ text: String) -> String { tr("מספר: %1", "Number: %1", args: ["\(text)"]) }
    public static var unknownNumber: String { tr("מספר לא ידוע", "Unknown number") }
    public static var callFromUnknown: String { tr("שיחה ממספר לא ידוע", "Call from an unknown number") }
    public static var sayNoteLine: String { tr("מה ששולחים מוקרא בקול בשיחה.", "What you send is read aloud in the call.") }
    public static var onlyWhileOpen: String { tr("אוזן מצלצלת רק כשהיא פתוחה או מאזינה. שיחות שהגיעו כשהייתה סגורה לא מופיעות בה.", "Ozen rings only while it is open or listening. It doesn’t show calls that came while it was closed.") }
    public static var turnOffForwardingToo: String { tr("אם השיחות עדיין מופנות לכאן, צריך לכבות גם את ההפניה. אחרת השיחות המופנות לא יגיעו אליכם.", "If calls are still forwarded here, turn that off too. Otherwise the forwarded calls won’t reach you.") }
    public static var forwardingCost: String { tr("שיחות מופנות עלולות להשתמש בדקות מהחבילה שלכם, ולעלות כסף נוסף אם המספר בחו״ל. כדאי לשאול את חברת הטלפון.", "Forwarded calls may use minutes from your plan, and can cost extra to a number abroad. Ask your phone company.") }
    public static var providerNumber: String { tr("המספר מהספק", "Number from the provider") }
    public static var unansweredTitle: String { tr("הפניית שיחות שלא עניתם להן", "Forward the calls you don’t take") }
    public static var unansweredHow: String { tr("הטלפון מצלצל כרגיל, גם כשאוזן סגורה. פותחים את אוזן, דוחים את השיחה, והיא מצלצלת כאן עם כתוביות. גם שיחות שלא עונים להן מגיעות לכאן.", "The phone rings as always, even when Ozen is closed. Open Ozen and decline the call, and it rings here with captions. Calls nobody takes come here too.") }
    public static var replacesVoicemail: String { tr("ההפניה באה במקום התא הקולי של חברת הטלפון. החברה יכולה להחזיר אותו.", "This takes the place of your phone company’s voicemail. The company can put it back.") }
    public static var numberFirst: String { tr("הקלידו למעלה את המספר מהספק, והקוד יופיע כאן.", "Type the number from the provider above, and the code appears here.") }
    public static var copyCode: String { tr("העתקת הקוד", "Copy the code") }
    public static var codeCopied: String { tr("הקוד הועתק", "Code copied") }
    public static var dialPaste: String { tr("פתחו את אפליקציית הטלפון והקישו על לוח מקשים. הקישו מעל הספרות, ואז על הדבק.", "Open the Phone app and tap Keypad. Tap above the digits, then tap Paste.") }
    public static var dialCall: String { tr("הקישו על כפתור החיוג הירוק, וחכו להודעה שזה הצליח.", "Tap the green call button, and wait for the message that it worked.") }
    public static var tryDeclining: String { tr("נסו: בקשו ממישהו להתקשר, פתחו את אוזן ודחו את השיחה.", "Try it: ask someone to call, open Ozen, and decline the call.") }
    public static var checkCode: String { tr("כדי לבדוק אם ההפניה פועלת, חייגו באותה דרך:", "To check whether it’s on, call this code the same way:") }
    public static var stopCode: String { tr("כדי לכבות את ההפניה, חייגו באותה דרך:", "To turn it off, call this code the same way:") }
    public static var everyCallTitle: String { tr("להפנות את כל השיחות במקום זה", "Forward every call instead") }
    public static var everyCallWarning: String { tr("הטלפון יפסיק לצלצל, וכל השיחות יגיעו לכאן. כשאוזן סגורה, אי אפשר להשיג אתכם.", "The phone stops ringing, and every call comes here. While Ozen is closed, nobody can reach you.") }
    public static var dontDeclineYet: String { tr("הקו שלכם מתחבר: עדיין לא לדחות", "Connecting your line: don’t decline yet") }
    public static var readyToDecline: String { tr("מוכן: דחו את השיחה והיא תגיע לכאן", "Ready: tap Decline and the call comes here") }
    public static var declineWontReach: String { tr("הקו שלכם לא מחובר: שיחה שתידחה לא תגיע לכאן", "Your line isn’t connected: a declined call won’t come here") }
    public static var phoneCallsOnly: String { tr("זה עובד בשיחות טלפון, לא בשיחות באפליקציות אחרות.", "This works for phone calls, not for calls in other apps.") }
}
