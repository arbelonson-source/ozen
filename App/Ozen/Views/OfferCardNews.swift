import SwiftUI
import OzenKit

struct OfferCardNews: ViewModifier {
    let card: OfferCardAnnouncer.Card?
    @State private var announcer = OfferCardAnnouncer()

    func body(content: Content) -> some View {
        content.onChange(of: card, initial: true) { _, card in
            if let title = announcer.toSay(card) { Announcement.post(title) }
        }
    }
}
