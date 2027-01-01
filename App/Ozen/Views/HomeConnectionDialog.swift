import OzenKit
import SwiftUI

struct HomeConnectionDialog: ViewModifier {
    let access: HomeAccess
    var settings = false

    func body(content: Content) -> some View {
        content
            .onAppear {
                if settings {
                    access.settingsOpen = true
                    access.opened()
                    Task { await access.review() }
                }
            }
            .onDisappear { if settings { access.settingsOpen = false } }
            .alert(
                tr("להתחבר למחשב בבית?", "Connect to the home computer?"),
                isPresented: Binding(
                    get: { access.settingsOpen == settings && access.question != nil },
                    set: { _ in }
                ),
                presenting: access.question
            ) { _ in
                Button(tr("להתחבר", "Connect")) { access.answer(true) }
                Button(tr("ביטול", "Cancel"), role: .cancel) { access.answer(false) }
            } message: { address in
                Text(tr(
                    "להתחבר בלי הצפנה? כל מחשב בכתובת %1 עלול לקבל את השמע של השיחות שלכם, גם ברשתות אחרות. הדרך הבטוחה להתחבר היא לסרוק את קוד ה־QR שעל מסך המחשב שלכם.",
                    "Connect without encryption? Any computer at %1 could receive the sound of your conversations, even on other networks. The safe way to connect is to scan the QR code on your computer.",
                    args: ["\u{2066}\(address)\u{2069}"]
                ))
            }
    }
}
