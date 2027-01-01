import OzenKit
import UIKit

@MainActor
enum RecordingShareNotice {
    static var waiting: String {
        tr("הקובץ ייפתח אחרי שהחלון הפתוח ייסגר.", "The file will open once the open dialog is closed.")
    }

    static func show(_ message: String, on controller: UIViewController?) {
        if let dialog = controller as? UIAlertController {
            var question = dialog.message ?? ""
            if question == message || question.hasSuffix("\n\n" + message) { return }
            if question == waiting {
                question = ""
            } else if question.hasSuffix("\n\n" + waiting) {
                question.removeLast(waiting.count + 2)
            }
            dialog.message = question.isEmpty ? message : question + "\n\n" + message
        }
        UIAccessibility.post(notification: .announcement, argument: message)
    }
}
